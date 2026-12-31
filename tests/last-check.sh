#!/bin/bash
# Tries the last check of the deploy pipeline, taken out of deploy.yml as it
# stands, against a made-up site and a made-up server. Needs ruby, python3 and
# curl: tests/last-check.sh [<deploy.yml>]
set -euo pipefail
file=${1:-$(dirname "$0")/../.github/workflows/deploy.yml}
work=$(mktemp -d); trap 'kill $(cat "$work"/pid 2>/dev/null) 2>/dev/null || true; rm -rf "$work"' EXIT
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["jobs"]["deploy"]["steps"].find { |s| s["name"] == "Prove that visitors get the new version" }["run"]' \
  "$file" > "$work/check.sh"

cat > "$work/site.py" <<'P'
import http.server
# The case is in the path: which places answer, in turn.
new = {"X-Served-By": "just-dashboard/gommit"}
places = {
    "new": [(200, new, "commit new")],
    "old": [(200, {}, "commit new")],
    "turns": [(200, new, "commit new")] * 4 + [(200, {}, "commit old")],
    "text": [(200, new, "commit old")],
    "kept": [(200, {**new, "CF-Cache-Status": "HIT"}, "Welcome, commit 0123456789ab")],
    "kept-old": [(200, {**new, "CF-Cache-Status": "HIT"}, "Welcome, commit ba9876543210")],
    "product": [(200, {"X-Served-By": "just-dashboard/sample"}, "commit new")],
    "down": [(502, new, "commit new")],
    "later": [(200, {}, "commit old")] * 5 + [(200, new, "commit new")] * 999,
}
asked = {}


class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        # Asked with anything added, Cloudflare would not show the page it keeps.
        if "?" in self.path:
            return self.send_error(400)
        case = self.path.strip("/")
        n = asked[case] = asked.get(case, -1) + 1
        code, head, body = places[case][n % len(places[case])]
        self.send_response(code)
        for name, value in head.items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *_):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
print(server.server_port, flush=True)
server.serve_forever()
P
python3 "$work/site.py" > "$work/port" & echo $! > "$work/pid"
until [ -s "$work/port" ]; do sleep 0.1; done
mkdir "$work/way" "$work/bin"
cat > "$work/way/server" <<S
#!/bin/sh
[ "\$(cat "$work/serving")" = yes ] && echo "SERVING \$2" || { echo "NOT SERVING ALONE"; exit 1; }
S
# No waiting between visits.
printf '#!/bin/sh\n' > "$work/bin/sleep"; chmod +x "$work/way/server" "$work/bin/sleep"

bad=0
try() { # what it must be, case, does the server run it alone, what it is, text
  echo "$3" > "$work/serving"
  code=0; PATH=$work/bin:$PATH RUNNER_TEMP=$work EXACT=x@sha256:1 PRODUCT=gommit CHECK_TEXT="${5:-commit new}" VERSION="" PAUSE=0 GITHUB_SHA=0123456789abcdef0123456789abcdef01234567 \
    CHECK_URL="http://127.0.0.1:$(cat "$work/port")/$2" bash "$work/check.sh" > "$work/out" 2>&1 || code=1
  if [ "$1 $code" = "green 0" ] || [ "$1 $code" = "red 1" ]; then echo "ok, $1: $4"
  else echo "WRONG, should be $1: $4"; cat "$work/out"; bad=1; fi
}
try green new yes "the new version answers"
try green later yes "the old place answers at first, then the new one"
try red old yes "the old place answers, even with the same text"
try red turns yes "old and new answer in turn"
try red text yes "the right place answers with the old version's text"
try red kept yes "Cloudflare answers from its memory, and the text does not name the commit" Welcome
try green kept yes "Cloudflare answers from its memory with this commit" "commit 0123456789ab"
try red kept-old yes "Cloudflare answers from its memory with an older commit" "commit 0123456789ab"
try red product yes "another product's site answers"
try red down yes "the site answers with an error"
try red new no "the server runs another version beside it"
exit $bad
