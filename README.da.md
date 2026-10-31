# FTPmote

[English](README.md) · **Dansk**

En lille macOS menubar-app der lægger filer fra en mappe på Mac'en op i en mappe
på en FTP-server.

**Denne app er skrevet af en maskinintelligens.** Al kode, alle kommentarer, app-ikonet
og denne README er lavet af Claude Opus 5 (Anthropic) efter beskrivelse fra et menneske.
Intet menneske har gennemgået koden linje for linje. Læs afsnittet
[Ansvarsfraskrivelse](#ansvarsfraskrivelse) inden du peger den på noget du holder af.

Den lever kun i menubaren — intet dock-ikon, intet vindue.
Klik på ikonet, tryk "Sync nu", og filerne er på serveren.

![Panelet mens to forbindelser kører](docs/panel-syncing.png)

Man opretter så mange navngivne forbindelser man vil. Hver har sin egen
kildemappe på Mac'en, sin egen mappe på serveren, sit eget login — og sin egen
"Sync nu"-knap. "Synkronisér alle" kører dem alle sammen på én gang, hver i sin
egen forbindelse.

Kun Apple-frameworks: SwiftUI, AppKit, Network og Security. Ingen
tredjepartsafhængigheder, ingen `curl` udenom — FTP-protokollen er skrevet i
Swift oven på `NWConnection`. Kræver macOS 14 eller nyere.

## Hvad en synkronisering gør

1. Finder filerne i kildemappen. Skjulte filer og undermapper er fra, indtil man
   slår dem til. `.DS_Store` kommer aldrig med.
2. Logger på serveren og går til destinationsmappen. **Mapper der mangler
   bliver oprettet** — også undermapper, når de er slået til.
3. For hver fil: er den der allerede i samme størrelse, springes den over
   (kan slås fra). Ellers lægges den op.
4. I **Flyt**-tilstand slettes den lokale fil — men først når serveren har
   kvitteret for netop den fil. Går noget galt undervejs, står resten stadig i
   kildemappen.

Det er en envejs-synkronisering: lokalt → server. Appen sletter aldrig noget på
serveren.

## Skærmbilleder

| | |
| --- | --- |
| ![Efter en kørsel](docs/panel-idle.png) | ![Fejltilstand](docs/panel-error.png) |
| Efter en kørsel | Serverens egen fejltekst vises som den er |

Forbindelsen redigeres i sit eget vindue:

![Editoren](docs/editor.png)

"Test forbindelse" logger på og går til destinationsmappen — altså præcis det en
synkronisering gør, lige indtil den første fil. Så fanger man et forkert kodeord
eller en forkert sti uden at røre noget.

## FTP, FTPS og sikkerhed

To valg under Sikkerhed:

- **FTP** — almindelig FTP, som regel port 21. Brugernavn, kodeord og filindhold
  går ukrypteret over nettet. Fint på et lukket net, skidt over internettet.
- **FTPS (implicit)** — TLS fra første byte, som regel port 990. Både login og
  filer er krypteret.

Eksplicit FTPS (`AUTH TLS` på port 21) er **ikke** med. Network.framework kan
ikke lægge TLS oven på en forbindelse der allerede er åben, og det er præcis det
eksplicit FTPS bygger på. Skal serveren bruges med `AUTH TLS`, kan denne app det
ikke. SFTP (som er SSH og ikke FTP) er heller ikke med.

Kodeordene ligger i login-nøgleringen, ikke i JSON-filen. Fordi appen kun er
ad-hoc-signeret, skifter dens signatur ved hvert build, og macOS spørger derfor
om lov første gang en ny kopi læser et gemt kodeord. Svar "Tillad altid".

Forbindelserne står i
`~/Library/Application Support/FTPmote/Connections.json` og kan redigeres i
hånden. Filen indeholder ikke kodeord.

## Byg

```bash
swift build
```

Kør direkte fra kommandolinjen (ikonet dukker op i menubaren):

```bash
swift run
```

## Lav .app-bundlen

```bash
./Scripts/make-app.sh
```

Det bygger release-konfigurationen og pakker binæren som `build/FTPmote.app`
med `LSUIElement`, så den ikke får dock-ikon. Læg den i `/Applications` med:

```bash
./Scripts/make-app.sh --install --open
```

## Afprøvning

```bash
./Scripts/verify-sync.sh
```

Starter `Scripts/test-ftpd.py` — en minimal FTP-server på maskinen — og kører
appens egen synkroniseringskode mod den. Den prøver EPSV, PASV-reserven,
undermapper, æøå og mellemrum i filnavne, en 900 KB binær fil, at kendte filer
springes over, at flyt-tilstanden tømmer kildemappen, og at et forkert kodeord
giver en fejl. Ingen rigtig server bliver rørt.

```bash
./Scripts/make-screenshots.sh
```

Tegner billederne i `docs/`. Det er renderinger af den faktiske UI-kode i
rigtige størrelser, ikke skærmbilleder af den kørende app.

## Ansvarsfraskrivelse

**Skrevet af en maskine.** Hele projektet er genereret af Claude Opus 5, en
sprogmodel fra Anthropic. Koden er afprøvet mod en FTP-server på loopback
(`Scripts/verify-sync.sh`), men den er ikke gennemgået linje for linje af et
menneske, ikke revideret af nogen med forstand på sikkerhed, og ikke afprøvet
mod en rigtig FTP-server i drift. Implicit FTPS er slet ikke afprøvet — der
findes ingen TLS i testserveren.

**Ingen garanti.** Appen leveres som den er, uden nogen form for garanti. Brug
den på eget ansvar. Hverken forfatteren, Anthropic eller nogen anden hæfter for
tabte filer, lækkede kodeord, nedbrudte servere eller andet der måtte følge af
at bruge den.

**Den flytter og sletter filer.** Vær klar over hvad "Flyt" betyder: filerne
bliver slettet lokalt, når serveren har kvitteret. Bagefter findes de kun på
serveren, og appen tager ingen kopi. Prøv den af på noget der ikke gør ondt at
miste, før du peger den på noget vigtigt. Hav en backup.

**Almindelig FTP er ukrypteret.** Bruger du den over internettet, kan både
kodeord og filindhold læses af enhver undervejs. Vælg FTPS, eller lad være med
at bruge den uden for et lukket net.

**Ikke sandkasset, ikke notariseret.** Appen er kun ad-hoc-signeret og kører
uden sandbox, så den kan læse de mapper du peger den på og komme frit på
nettet. Den er ikke igennem Apples notarisering, og macOS vil advare første
gang du åbner den.

Appen er lavet til privat brug og er ikke forbundet med noget firma eller
produkt.
