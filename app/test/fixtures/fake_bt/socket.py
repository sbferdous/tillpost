"""A stand-in for Python's socket module in tests: a Bluetooth printer that takes a chunk every FAKE_PACE seconds,
can stall after FAKE_STALL_AT bytes, or refuse the connection. Everything it receives is appended to FAKE_OUT."""
import os, time

AF_BLUETOOTH = SOCK_STREAM = BTPROTO_RFCOMM = SOL_SOCKET = SO_SNDBUF = 1


class socket:
    def __init__(self, *a):
        self.got = 0

    def settimeout(self, t):
        pass

    def setsockopt(self, *a):
        pass

    def connect(self, addr):
        if os.environ.get("FAKE_NO_CONNECT"):
            raise OSError("[Errno 112] Host is down")

    def sendall(self, b):
        stall = int(os.environ.get("FAKE_STALL_AT", "-1"))
        if 0 <= stall <= self.got:
            raise TimeoutError("timed out")
        time.sleep(float(os.environ.get("FAKE_PACE", "0.01")))
        self.got += len(b)
        with open(os.environ["FAKE_OUT"], "ab") as f:
            f.write(b)

    def close(self):
        pass
