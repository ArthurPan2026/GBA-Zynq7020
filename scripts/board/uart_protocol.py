"""Framed requests for stand-alone board tools (one outstanding request)."""
import secrets
import time


class ProtocolError(RuntimeError):
    pass


class Session:
    def __init__(self, write, read):
        self.write = write
        self.read = read
        self.pending = bytearray()
        self.identifier = secrets.randbelow(2147483647)

    def __enter__(self):
        if self.ask("protocol info", 4) != "protocol=1\r\n":
            raise ProtocolError("UART protocol negotiation failed")
        return self

    def __exit__(self, kind, failure, trace):
        try:
            self.ask("protocol exit", 4)
        except (OSError, ProtocolError) as error:
            if failure is None:
                raise
            failure.add_note(str(error))

    def ask(self, command, timeout):
        self.identifier = self.identifier % 2147483647 + 1
        tag = f"@{self.identifier} ".encode("ascii")
        wire = tag + command.encode("utf-8")
        if not command or any(ord(c) < 32 or ord(c) == 127 for c in command) or len(wire) > 191:
            raise ProtocolError("Invalid or overlong UART command")
        deadline = time.monotonic() + timeout
        if self.write(wire + b"\r") != len(wire) + 1:
            raise ProtocolError("Incomplete UART write")
        body = []
        started = False
        while (left := deadline - time.monotonic()) > 0:
            if b"\n" not in self.pending:
                self.pending.extend(self.read(left))
                if len(self.pending) > 8192:
                    raise ProtocolError("UART framing lost")
                continue
            pos = self.pending.index(10) + 1
            line = bytes(self.pending[:pos])
            del self.pending[:pos]
            if not line.startswith(tag):
                if started and line.startswith(b"@"):
                    raise ProtocolError("Unexpected response identifier")
                continue
            item = line[len(tag):]
            if not item.endswith(b"\r\n") or b"\r" in item[:-2] or b"\0" in item:
                raise ProtocolError("Damaged UART frame")
            if item == b"BEGIN\r\n" and not started:
                started = True
            elif started and item.startswith(b"DATA "):
                body.append(item[5:].decode("utf-8"))
            elif started and item == b"END status=OK code=0\r\n":
                return "".join(body)
            else:
                raise ProtocolError(f"UART request {self.identifier} failed {item!r}")
        raise ProtocolError(f"UART request {self.identifier} timed out")
