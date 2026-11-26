import hashlib
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


root, port_file = map(Path, sys.argv[1:])
versions = {
    "openfood_poc": "0.1.0",
    "openfood_poc_ios": "0.1.0",
    "openfood_poc_web": "0.1.0",
    "openfood_poc_android": "0.1.0",
    "poc_off": "0.0.1",
    "poc_usda": "0.0.1",
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        route = self.path.split("?")[0]
        package = route.rsplit("/", 1)[-1]
        if route.startswith("/api/packages/") and package in versions:
            archive = (root / f"{package}.tar.gz").read_bytes()
            pubspec = {
                "name": package,
                "version": versions[package],
                "environment": {"sdk": ">=3.0.0 <4.0.0"},
            }
            if package == "openfood_poc_web":
                pubspec["environment"]["sdk"] = "^3.3.0"
            if package == "openfood_poc_ios":
                pubspec["dependencies"] = {
                    "flutter": {"sdk": "flutter"},
                    "flutter_rust_bridge": "2.13.0",
                }
            elif package in ("openfood_poc", "openfood_poc_web", "openfood_poc_android"):
                pubspec["dependencies"] = {"flutter_rust_bridge": "2.13.0"}
            version = {
                "version": versions[package],
                "pubspec": pubspec,
                "archive_url": f"http://127.0.0.1:{self.server.server_port}/archive/{package}",
                "archive_sha256": hashlib.sha256(archive).hexdigest(),
            }
            self.respond(json.dumps({"name": package, "latest": version, "versions": [version]}).encode(),
                         "application/json")
        elif route.startswith("/archive/") and package in versions:
            self.respond((root / f"{package}.tar.gz").read_bytes(), "application/gzip")
        else:
            self.send_error(404)

    def respond(self, content, mime):
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)


with HTTPServer(("127.0.0.1", 0), Handler) as server:
    port_file.write_text(str(server.server_port))
    server.serve_forever()
