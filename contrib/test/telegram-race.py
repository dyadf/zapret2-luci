"""Run with unshare -nm --propagation private python3 contrib/test/telegram-race.py ROOTFS25."""
from concurrent.futures import ThreadPoolExecutor
import contextlib
import errno
import os
from pathlib import Path
import socket
import shutil
import sys
import struct
import subprocess
import tempfile
import time

# Same synthetic client hello as section 29. No public routes or user credentials.
HELLO = bytes.fromhex('f61f54f9e92dff37c967aa9fb6de01178dcd9cc33c39b7e148b337494e86f1ec'
                      '941ca9fb1e4a9035da1dbc9b10785b132ac50662f2c217e55abc9e2c49e70c7a')
UPGRADE = b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n'


def serve(listener, delay, deliveries):
    listener.settimeout(8)
    conn, _ = listener.accept()
    with conn:
        conn.settimeout(6)
        request = b''
        while not request.endswith(b'\r\n\r\n'):
            part = conn.recv(4096)
            if not part:
                return
            request += part
        time.sleep(abs(delay))
        if delay < 0:
            conn.sendall(b'HTTP/1.1 503 Unavailable\r\n\r\n')
            return
        try:
            conn.sendall(UPGRADE)
            frame = b''
            while len(frame) < 70:
                part = conn.recv(70-len(frame))
                if not part:
                    break
                frame += part
            if frame:
                deliveries.append((listener.getsockname()[0], bytes(
                    b ^ frame[2+i % 4] for i, b in enumerate(frame[6:]))))
                for _ in range(4):
                    conn.sendall(b'\x82\x7e\x40\x00' + b'A'*16384)
                    time.sleep(.105)
        except (BrokenPipeError, ConnectionResetError):
            pass


def download(source):
    for _ in range(100):
        try:
            client = socket.create_connection(('127.0.0.1', 18482), timeout=7,
                                              source_address=(source, 0))
            break
        except ConnectionRefusedError:
            time.sleep(.02)
    else:
        raise RuntimeError('relay did not start')
    with client:
        start = time.monotonic()
        client.sendall(HELLO)
        received = b''
        while len(received) < 65536:
            part = client.recv(65536-len(received))
            if not part:
                break
            received += part
        elapsed = time.monotonic()-start
    return received, elapsed


def check(root, delays, winner, speed_test=False, two_peers=False):
    with contextlib.ExitStack() as stack:
        lines, tasks, deliveries = [], [], []
        pool = stack.enter_context(ThreadPoolExecutor(max_workers=2))
        for i, delay in enumerate(delays):
            ip = '127.77.0.%d' % (i+1)
            lines.append('wk%d.test %s testsecret' % (i, ip))
            listener = stack.enter_context(socket.create_server((ip, 18843)))
            tasks.append(pool.submit(serve, listener, delay, deliveries))
            if two_peers:
                tasks.append(pool.submit(serve, listener, delay, deliveries))
        (root/'tmp/workers').write_text('\n'.join(lines)+'\n')
        proc = subprocess.Popen(['chroot', str(root), '/usr/bin/ucode', '/tmp/tgws.uc',
                                 '/tmp/stats', 'L18482=2', 'Wf=/tmp/workers', 'W=0', 'TLS'])
        try:
            received, elapsed = download('127.0.0.9')
            if speed_test:
                assert received == b'A'*65536
                received, elapsed = download('127.0.0.9')
            if two_peers:
                assert received == b'A'*65536
                received, elapsed = download('127.0.0.10')
            for task in tasks:
                task.result()
            assert proc.poll() is None
            if winner:
                assert received == b'A'*65536 and elapsed < 2.8, (elapsed, len(received))
                expected = [('127.77.0.%d' % winner, HELLO)]
                if speed_test or two_peers:
                    expected.insert(0, ('127.77.0.1', HELLO))
                assert deliveries == expected, deliveries
            else:
                assert not received and not deliveries and 2.9 <= elapsed < 4.7, elapsed
            for _ in range(100):
                stats = (root/'tmp/stats').read_text()
                if 'device 127.0.0.9 ' in stats:
                    break
                time.sleep(.1)
            assert 'testsecret' not in stats and 'device 127.0.0.9 0 ' in stats, stats
            if two_peers:
                for ip in ['127.0.0.9', '127.0.0.10']:
                    assert f'device {ip} 0 1 0 0 ' in stats, stats
                assert stats.count(' 65536 1 0\n') == 2, stats
            elif speed_test:
                assert 'race 0 0' in stats and 'wk1.test media' in stats, stats
                assert ' 131072 2 0' in stats, stats
            elif winner:
                assert 'race 1 %d\n' % (winner == 2) in stats, stats
                assert ' 65536 1 %d\n' % (winner == 2) in stats, stats
                assert any(int(row.split()[3]) > 0 for row in stats.splitlines()
                           if row.startswith('health ')), stats
            else:
                assert 'device 127.0.0.9 0 0 1 1 ' in stats, stats
                assert 'deverr 127.0.0.9 upgrade-timeout 1 ' in stats, stats
            print('PASS', delays, 'winner', winner, 'seconds', round(elapsed, 2), flush=True)
        finally:
            proc.terminate()
            proc.wait()


def reset_series(root):
    # A reset on an established LAN connection and an orderly close on another.
    (root/'tmp/workers').write_text('wk0.test 127.77.0.1 testsecret\n')
    with socket.create_server(('127.77.0.1', 18843)) as listener:
        listener.settimeout(4)
        proc = subprocess.Popen(['chroot', str(root), '/usr/bin/ucode', '/tmp/tgws.uc',
                                 '/tmp/stats', 'L18482=2', 'Wf=/tmp/workers', 'W=0', 'TLS'])
        try:
            time.sleep(.2)
            for i in range(6):
                ip = '127.0.0.9' if i < 5 else '127.0.0.10'
                with socket.create_connection(('127.0.0.1', 18482), timeout=4,
                                              source_address=(ip, 0)) as client:
                    client.sendall(HELLO)
                    upstream, _ = listener.accept()
                    with upstream:
                        upstream.settimeout(4)
                        request = b''
                        while not request.endswith(b'\r\n\r\n'):
                            part = upstream.recv(4096)
                            assert part
                            request += part
                        upstream.sendall(UPGRADE)
                        assert upstream.recv(70)
                        upstream.sendall(b'\x82\x01A')
                        assert client.recv(1) == b'A'
                        if i < 5:
                            client.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER,
                                              struct.pack('ii', 1, 0))
                        client.close()
                        assert upstream.recv(1) == b''
            for _ in range(100):
                stats = (root/'tmp/stats').read_text()
                if 'cl wk-client 1\n' in stats:
                    break
                time.sleep(.1)
            assert 'cl wk-error-c 5\n' in stats and 'cl wk-client 1\n' in stats, stats
            errors = [line.split() for line in stats.splitlines() if line.startswith('deverr ')]
            assert len(errors) == 1, stats
            row = errors[0]
            assert row[1:4] == ['127.0.0.9', 'error-c', '5'] and int(row[4]) > 0, stats
            assert row[5:] == [str(errno.ECONNRESET), '1', 'wk0.test'], stats
            event_file = root/'tmp/stats.events'
            assert event_file.stat().st_mode & 0o777 == 0o600
            events = [line.split('|') for line in event_file.read_text().splitlines()]
            assert len(events) == 5 and len({r[3] for r in events}) == 5, events
            for event in events:
                assert len(event) == 12 and event[2] == '127.0.0.9' and int(event[3]) > 0
                assert event[4:7] == ['error-c', str(errno.ECONNRESET), 'wk0.test']
                assert int(event[9]) >= 0 and event[10:] == ['0','0']
            print('PASS five LAN resets and one orderly close', row, flush=True)
        finally:
            proc.terminate()
            proc.wait()


if __name__ == '__main__':
    assert os.readlink('/proc/self/ns/net') != os.readlink('/proc/1/ns/net')
    subprocess.run(['ip', 'link', 'set', 'lo', 'up'], check=True)
    with tempfile.TemporaryDirectory(dir="/root") as temp:
        root = Path(temp)
        source = Path(sys.argv[1])
        for pattern in ['lib/*.so*', 'usr/lib/*.so*', 'usr/lib/ucode/socket.so',
                        'usr/lib/ucode/fs.so', 'usr/bin/ucode']:
            for lib in source.glob(pattern):
                dest = root/lib.relative_to(source)
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(lib, dest, follow_symlinks=False)
        (root/'tmp').mkdir(exist_ok=True)
        (root/'tmp/tgws.uc').write_bytes(Path('tools/root/usr/share/zapret2-luci/tgws.uc').read_bytes())
        (root/'dev').mkdir(exist_ok=True)
        if not (root/'dev/urandom').exists():
            subprocess.run(['mknod', str(root/'dev/urandom'), 'c', '1', '9'], check=True)
        reset_series(root)
        # Fill the ring and verify eviction and restart retention on the next failure.
        log = root/'tmp/stats.events'
        log.write_text(''.join(f'tgevent|{i}|127.0.0.8|42|stall|0|test|0|0|-1|0|0\n'
                               for i in range(256)))
        check(root, [2, 0], 2)
        check(root, [1.2, 1], 1)
        check(root, [-1.1, .6], 2)
        check(root, [1.4, -.1], 1)
        check(root, [4], None)
        rows = log.read_text().splitlines()
        assert len(rows) == 256 and rows[0].startswith('tgevent|1|'), rows[:2]
        assert '|upgrade-timeout|' in rows[-1] and 'testsecret' not in log.read_text()
        minutes = (root/'tmp/stats.events.minutes').read_text().splitlines()
        assert sum(int(x.split()[1]) for x in minutes) >= 6, minutes
        print('PASS log rotation and retention', flush=True)
        check(root, [0], 1, two_peers=True)
        check(root, [0, 0], 2, speed_test=True)
