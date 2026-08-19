#!/usr/bin/env bash
# verify-sync.sh — kører appens egen synkroniseringskode mod en FTP-server på
# maskinen og kontrollerer at filerne kommer frem bit for bit.
#
# Serveren er Scripts/test-ftpd.py: en minimal FTP-server der kun kan det
# klienten bruger. Den findes for at kunne prøve protokollen af uden at røre en
# rigtig server — med både EPSV og PASV, undermapper, æøå og mellemrum i
# filnavne, en stor binær fil, flyt-tilstand og et forkert kodeord.
#
# Portene findes ledige ved kørsel, og hver server får sin egen tomme rodmappe.
# Faste porte gav falske "sprunget over": en glemt server fra en tidligere
# kørsel svarede i stedet, og den havde filerne i forvejen.
#
# Brug:
#   ./Scripts/verify-sync.sh

set -uo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
PIDS=()
cleanup() {
  for pid in "${PIDS[@]:-}"; do kill "$pid" 2>/dev/null || true; done
  rm -rf "$WORK"
}
trap cleanup EXIT

fejl=0

echo "==> Bygger testbinæren"
cp Scripts/verify-sync.swift "$WORK/main.swift"   # top-level kode kræver main.swift
if ! swiftc -o "$WORK/verify" \
  Sources/FTPmote/FTPClient.swift \
  Sources/FTPmote/ConnectionStore.swift \
  Sources/FTPmote/SyncRunner.swift \
  Sources/FTPmote/Keychain.swift \
  "$WORK/main.swift" \
  -target arm64-apple-macos14.0 2>"$WORK/build.log"; then
  grep "error:" "$WORK/build.log" | head -10
  echo "==> Kunne ikke bygge"
  exit 1
fi

# Kildemappen: en tekstfil, et navn med mellemrum og æøå, en undermappe og en
# stor binær fil — de fire ting der plejer at knække en FTP-klient. .DS_Store
# skal blive liggende.
SRC="$WORK/kilde"
mkdir -p "$SRC/undermappe"
printf 'hej verden\n' > "$SRC/a.txt"
printf 'ÆØÅ\n' > "$SRC/bæ rø.txt"
printf 'i en undermappe\n' > "$SRC/undermappe/dyb.txt"
dd if=/dev/urandom of="$SRC/stor.bin" bs=1024 count=900 2>/dev/null
touch "$SRC/.DS_Store"
FILER=(a.txt "bæ rø.txt" stor.bin undermappe/dyb.txt)

ledig_port() {
  python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()'
}

# Starter en server og sætter $PORT og $ROOT. Rodmappen er tom hver gang.
start_server() {
  local flag="${1:-}"
  PORT="$(ledig_port)"
  ROOT="$WORK/server-$PORT"
  mkdir -p "$ROOT"
  python3 Scripts/test-ftpd.py --root "$ROOT" --port "$PORT" $flag > "$WORK/ftpd-$PORT.log" 2>&1 &
  PIDS+=($!)
  disown %% 2>/dev/null   # ellers larmer jobkontrollen når de ryddes op
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    grep -q "lytter på" "$WORK/ftpd-$PORT.log" 2>/dev/null && return 0
    sleep 0.3
  done
  echo "    testserveren startede ikke på $PORT"; fejl=1; return 1
}

tjek_filer() {
  local root="$1" sammenlign="$2"
  for relativ in "${FILER[@]}"; do
    local target="$root/web/assets/$relativ"
    if [ ! -f "$target" ]; then
      echo "    MANGLER på serveren: $relativ"; fejl=1; continue
    fi
    if [ "$sammenlign" = "ja" ] && ! cmp -s "$SRC/$relativ" "$target"; then
      echo "    AFVIGER fra kilden: $relativ"; fejl=1
    fi
  done
  if [ -f "$root/web/assets/.DS_Store" ]; then
    echo "    .DS_Store blev sendt med"; fejl=1
  fi
}

echo "==> EPSV, kopiér"
start_server && {
  "$WORK/verify" 127.0.0.1 "$PORT" test test /web/assets "$SRC" kopi || fejl=1
  tjek_filer "$ROOT" ja
  echo "==> Samme server igen — alt skal springes over"
  ud="$("$WORK/verify" 127.0.0.1 "$PORT" test test /web/assets "$SRC" kopi)"
  echo "$ud" | sed 's/^/  /'
  echo "$ud" | grep -q "4 sprunget over" || { echo "    forventede 4 sprunget over"; fejl=1; }
}

echo "==> PASV-reserve (serveren afviser EPSV)"
start_server --no-epsv && {
  "$WORK/verify" 127.0.0.1 "$PORT" test test /web/assets "$SRC" kopi || fejl=1
  grep -q "C: PASV" "$WORK/ftpd-$PORT.log" || { echo "    PASV blev aldrig brugt"; fejl=1; }
  tjek_filer "$ROOT" ja
}

echo "==> Forkert kodeord"
start_server && {
  if "$WORK/verify" 127.0.0.1 "$PORT" test forkert /web/assets "$SRC" kopi; then
    echo "    burde have fejlet"; fejl=1
  fi
}

echo "==> Flyt — kildemappen skal være tom bagefter"
start_server && {
  "$WORK/verify" 127.0.0.1 "$PORT" test test /web/assets "$SRC" flyt || fejl=1
  tjek_filer "$ROOT" nej
  tilbage=$(find "$SRC" -type f ! -name '.DS_Store' | wc -l | tr -d ' ')
  if [ "$tilbage" != "0" ]; then
    echo "    $tilbage filer blev liggende lokalt"; fejl=1
  fi
  [ -f "$SRC/.DS_Store" ] || { echo "    .DS_Store blev slettet lokalt"; fejl=1; }
}

if [ "$fejl" -eq 0 ]; then
  echo "==> Alt i orden"
else
  echo "==> Noget fejlede"
fi
exit "$fejl"
