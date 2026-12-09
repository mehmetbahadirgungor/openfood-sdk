"""Serve only the staged SDK and its cached runtime dependencies for smoke tests."""

import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
import tarfile
from urllib.parse import urljoin, urlparse, urlsplit
from urllib.request import url2pathname

import yaml


workspace, config_path, graph_path, port_path = map(Path, sys.argv[1:])
archives = workspace / 'archives'
graph = {entry['name']: entry for entry in json.loads(graph_path.read_text())['packages']}
config = {entry['name']: entry['rootUri'] for entry in json.loads(config_path.read_text())['packages']}
packages = {}


def register(directory, archive):
    pubspec = yaml.safe_load((directory / 'pubspec.yaml').read_text(encoding='utf-8'))
    if not archive.exists():
        with tarfile.open(archive, mode='w:gz') as bundle:
            for child in sorted(directory.iterdir()):
                bundle.add(child, arcname=child.name)
    with archive.open('rb') as data:
        digest = hashlib.sha256()
        for chunk in iter(lambda: data.read(1024 * 1024), b''):
            digest.update(chunk)
    entry = {
        'version': str(pubspec['version']),
        'pubspec': pubspec,
        'archive_sha256': digest.hexdigest(),
    }
    packages[pubspec['name']] = (entry, archive)


def mirror_dependency(name):
    if name in packages:
        return
    uri = urlparse(urljoin(config_path.as_uri(), config[name]))
    if uri.scheme != 'file':
        raise ValueError('The package cache must be available locally')
    register(Path(url2pathname(uri.path)), archives / f'{name}.tar.gz')
    for dependency in graph[name]['directDependencies']:
        mirror_dependency(dependency)


for name in ('openfood', 'openfood_off', 'openfood_usda'):
    register(workspace / 'staging' / name, archives / f'{name}.tar.gz')
for dependency in graph['openfood']['directDependencies']:
    mirror_dependency(dependency)


class Registry(BaseHTTPRequestHandler):
    def do_GET(self):
        route = urlsplit(self.path).path
        _, _, name = route.rpartition('/')
        if name not in packages:
            self.send_error(404)
            return
        entry, archive = packages[name]
        if route == f'/api/packages/{name}':
            url = f'http://127.0.0.1:{self.server.server_port}/archive/{name}'
            version = dict(entry, archive_url=url)
            data = json.dumps({'name': name, 'latest': version, 'versions': [version]}).encode()
            content_type = 'application/json'
        elif route == f'/archive/{name}':
            data = archive.read_bytes()
            content_type = 'application/gzip'
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)


with ThreadingHTTPServer(('127.0.0.1', 0), Registry) as server:
    port_path.write_text(str(server.server_port))
    server.serve_forever()
