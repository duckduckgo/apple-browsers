"""The fixture server: the skill's fixture pages at /, and files a proof serves (steps.serve) at /served/.

Run as a script: fixture_server.py <port> <fixture dir> <served dir>. Binds 127.0.0.1, which the simulator reaches.
"""
import http.server, sys


def main(port, fixture, served):
    class Handler(http.server.SimpleHTTPRequestHandler):
        def translate_path(self, path):
            if path.startswith("/served/"):
                self.directory, path = served, path[len("/served"):]
            else:
                self.directory = fixture
            return super().translate_path(path)

    http.server.ThreadingHTTPServer(("127.0.0.1", int(port)), Handler).serve_forever()


if __name__ == "__main__":
    main(*sys.argv[1:])
