#!/usr/bin/env python3
# test-run.py: draw docs/img/test-run.svg from the log of one "tools/vm/vm.sh test" run; every line shown is copied from the log.
#
#   tools/readme-images/test-run.py <vm log> "<date of the run>" > docs/img/test-run.svg
#
# It is an excerpt and its title says so: most lines of the log are left
# out. The one line not shown whole is "PASSED: ...", cut before the local
# path that follows it.
import re
import sys
from xml.sax.saxutils import escape

# Lines to show, in log order. Each pattern must match one line after the
# previous match, or the script stops: a picture of a run that did not
# produce these lines must not be drawn.
WANTED = [
    r"^### Before: what the stock release can do$",
    r"^OpenSSH_\S+ ",
    r"^stock: ssh-keygen -t mldsa44-ed25519 fails: ",
    r"^== Default mode: ",
    r"^ok   new client, ML-DSA key .*kex=mlkem768x25519-sha256",
    r"^ok   distribution client, existing Ed25519 key .*kex=",
    r"^== File transfer: ",
    r"^ok   new client, ML-DSA key .*sftp and scp",
    r"^ok   distribution client, existing Ed25519 key .*sftp and scp",
    r"^== strict full: ",
    r"^ok   new client, ML-DSA key .*hostkey=ssh-mldsa44-ed25519",
    r"^ok   existing Ed25519 key .*refused",
    r"^== Side by side$",
    r"^ok   port 22 ",
    r"^ok   port 4422 ",
    r"^== on: sshd-pq takes port 22, sessions survive$",
    r"^ok   state: trial$",
    r"^ok   port 22 +SSH-2.0-OpenSSH_10",
    r"^ok   confirm refused from a session of the old sshd$",
    r"^== Not confirmed: it goes back by itself$",
    r"^ok   port 22 ",
    r"^== on, then confirm from a login through sshd-pq$",
    r"^ok   state: switched$",
    r"^== The confirmed switch survives a reboot$",
    r"^ok   /etc/ssh is byte for byte as at the start \(while sshd-pq serves port 22",
    r"^== A configuration that \S+ rejects: systemd hands port 22 back$",
    r"^ok   port 22 ",
    r"^== off: the distribution's sshd is back$",
    r"^ok   /etc/ssh is byte for byte as at the start \(after trial",
    r"^== Removing the package while switched hands port 22 back first$",
    r"^ok   /etc/ssh is byte for byte as at the start \(after removing the package",
    r"^### PASSED: ",
]

FONT = "ui-monospace, SFMono-Regular, 'SF Mono', Menlo, Consolas, 'Liberation Mono', monospace"
SIZE, LINE, GAP, CHAR, PAD, BAR = 12, 18, 9, 7.25, 18, 34


def main():
    log_path, date = sys.argv[1], sys.argv[2]
    lines = open(log_path, encoding="utf-8", errors="replace").read().splitlines()
    system = next(l[4:] for l in lines if l.startswith("up: "))
    checks = sum(1 for l in lines if l.startswith("ok "))
    series_arch = next(l for l in lines if l.startswith("### PASSED: ")).split()[2:4]

    shown, at = [], 0
    for pattern in WANTED:
        for index in range(at, len(lines)):
            if re.search(pattern, lines[index]):
                break
        else:
            sys.exit("test-run.py: no line matches %r after line %d" % (pattern, at))
        text = lines[index]
        if shown and text.startswith(("== ", "### ")):
            shown.append(None)
        if text.startswith("### PASSED: "):
            text = text.split(" Packages:")[0]
        shown.append(text)
        at = index + 1
    width = int(max(len(t) for t in shown if t) * CHAR + 2 * PAD)
    gaps = sum(1 for t in shown if t is None)
    height = BAR + PAD + (len(shown) - gaps) * LINE + gaps * GAP + PAD - 6

    out = []
    out.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" width="%d" height="%d" role="img" aria-labelledby="t d">' % (width, height, width, height))
    title = "tools/vm/vm.sh test %s: %s, %s, %d checks passed (excerpt)" % (series_arch[0], system, date, checks)
    out.append('  <title id="t">%s</title>' % escape(title))
    out.append('  <desc id="d">Excerpt of the test log: the stock release cannot make an ML-DSA key; with openssh-pq, logins use ML-KEM, files transfer unchanged, the switch moves port 22 and back, and /etc/ssh stays byte for byte the same.</desc>')
    out.append('  <rect x="0.5" y="0.5" width="%d" height="%d" rx="8" fill="#0d1117" stroke="#30363d"/>' % (width - 1, height - 1))
    out.append('  <path d="M0.5 %d V8.5 a8 8 0 0 1 8 -8 H%.1f a8 8 0 0 1 8 8 V%d z" fill="#161b22" stroke="#30363d"/>' % (BAR, width - 8.5, BAR))
    for i, colour in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        out.append('  <circle cx="%d" cy="17" r="5.5" fill="%s"/>' % (20 + i * 18, colour))
    out.append('  <text x="%d" y="21" font-family="%s" font-size="12" fill="#8b949e">%s</text>' % (84, FONT, escape(title)))
    out.append('  <g font-family="%s" font-size="%d" xml:space="preserve">' % (FONT, SIZE))
    y = BAR + PAD + 6
    for text in shown:
        if text is None:
            y += GAP
            continue
        if text.startswith("### "):
            out.append('    <text x="%d" y="%d" fill="#f0f6fc" font-weight="bold">%s</text>' % (PAD, y, escape(text)))
        elif text.startswith("== "):
            out.append('    <text x="%d" y="%d" fill="#79c0ff" font-weight="bold">%s</text>' % (PAD, y, escape(text)))
        elif text.startswith("ok "):
            out.append('    <text x="%d" y="%d" fill="#c9d1d9"><tspan fill="#3fb950" font-weight="bold">ok</tspan>%s</text>' % (PAD, y, escape(text[2:])))
        else:
            out.append('    <text x="%d" y="%d" fill="#c9d1d9">%s</text>' % (PAD, y, escape(text)))
        y += LINE
    out.append("  </g>")
    out.append("</svg>")
    print("\n".join(out))


main()
