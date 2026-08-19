#!/usr/bin/env python3
"""Minimal FTP-server til at afprøve FTPClient. Kun det klienten bruger."""
import os, socket, sys, threading, argparse

class Session(threading.Thread):
    def __init__(self, conn, root, user, password, allow_epsv):
        super().__init__(daemon=True)
        self.conn = conn
        self.root = os.path.realpath(root)
        self.cwd = self.root
        self.user = user
        self.password = password
        self.allow_epsv = allow_epsv
        self.pasv = None
        self.authed = False

    def reply(self, text):
        print("  S:", text, flush=True)
        self.conn.sendall((text + "\r\n").encode())

    def run(self):
        f = self.conn.makefile("rb")
        self.reply("220 test-ftpd klar")
        try:
            while True:
                line = f.readline()
                if not line:
                    break
                line = line.decode("utf-8", "replace").strip()
                print("  C:", line, flush=True)
                parts = line.split(" ", 1)
                cmd = parts[0].upper()
                arg = parts[1] if len(parts) > 1 else ""
                handler = getattr(self, "cmd_" + cmd, None)
                if handler is None:
                    self.reply("500 ukendt kommando")
                else:
                    handler(arg)
        except (ConnectionError, OSError) as e:
            print("  ! session:", e, flush=True)
        finally:
            self.conn.close()

    # --- login ---
    def cmd_USER(self, arg):
        self.reply("331 kodeord tak") if arg == self.user else self.reply("530 ukendt bruger")

    def cmd_PASS(self, arg):
        if arg == self.password:
            self.authed = True
            self.reply("230 logget ind")
        else:
            self.reply("530 forkert kodeord")

    def cmd_QUIT(self, arg):
        self.reply("221 farvel")

    def cmd_OPTS(self, arg):
        self.reply("200 ok")

    def cmd_TYPE(self, arg):
        self.reply("200 ok")

    def cmd_PWD(self, arg):
        self.reply('257 "%s"' % ("/" + os.path.relpath(self.cwd, self.root).replace(".", "")))

    # --- mapper ---
    def resolve(self, arg):
        base = self.root if arg.startswith("/") else self.cwd
        path = os.path.realpath(os.path.join(base, arg.lstrip("/")))
        if not path.startswith(self.root):
            return None
        return path

    def cmd_CWD(self, arg):
        path = self.resolve(arg)
        if path and os.path.isdir(path):
            self.cwd = path
            self.reply("250 ok")
        else:
            self.reply("550 findes ikke")

    def cmd_MKD(self, arg):
        path = self.resolve(arg)
        if path is None:
            self.reply("550 nej")
        elif os.path.exists(path):
            self.reply("550 findes allerede")
        else:
            os.makedirs(path)
            self.reply('257 "%s" oprettet' % arg)

    def cmd_SIZE(self, arg):
        path = self.resolve(arg)
        if path and os.path.isfile(path):
            self.reply("213 %d" % os.path.getsize(path))
        else:
            self.reply("550 findes ikke")

    # --- data ---
    def listen_data(self):
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        sock.listen(1)
        self.pasv = sock
        return sock.getsockname()[1]

    def cmd_EPSV(self, arg):
        if not self.allow_epsv:
            self.reply("500 EPSV ikke understøttet")
            return
        port = self.listen_data()
        self.reply("229 Entering Extended Passive Mode (|||%d|)" % port)

    def cmd_PASV(self, arg):
        port = self.listen_data()
        self.reply("227 Entering Passive Mode (127,0,0,1,%d,%d)" % (port >> 8, port & 0xFF))

    def cmd_STOR(self, arg):
        if self.pasv is None:
            self.reply("425 ingen dataforbindelse")
            return
        path = self.resolve(arg)
        if path is None:
            self.reply("550 nej")
            return
        self.reply("150 klar")
        data, _ = self.pasv.accept()
        total = 0
        with open(path, "wb") as out:
            while True:
                chunk = data.recv(65536)
                if not chunk:
                    break
                out.write(chunk)
                total += len(chunk)
        data.close()
        self.pasv.close()
        self.pasv = None
        self.reply("226 %d bytes modtaget" % total)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--port", type=int, default=2121)
    ap.add_argument("--user", default="test")
    ap.add_argument("--password", default="test")
    ap.add_argument("--no-epsv", action="store_true")
    args = ap.parse_args()

    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", args.port))
    srv.listen(5)
    print("lytter på %d, root=%s, epsv=%s" % (args.port, args.root, not args.no_epsv), flush=True)
    while True:
        conn, _ = srv.accept()
        Session(conn, args.root, args.user, args.password, not args.no_epsv).start()

main()
