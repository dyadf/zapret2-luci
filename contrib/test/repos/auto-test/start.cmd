@echo off
set "BIN=%~dp0bin\"
start "x: %~n0" /min "%BIN%winws2.exe" --wf-tcp-out=443 ^
--blob=mine:@"%BIN%mine.bin" ^

--name="two words" --filter-tcp=443 --hostlist="%BIN%list.txt" ^
  --payload=tls_client_hello --lua-desync=fake:blob=mine:repeats=3 --lua-desync=multisplit:pos=12 --new ^
--filter-udp=443 --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=16
