#!/usr/bin/env bash
# Run as an ordinary user on a disposable Linux runner. No sesman or login.
set -euo pipefail
viewer="$PWD/bloodrdp"
work=$(mktemp -d)
cleanup() {
    if [[ -n ${pid:-} ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
    fi
    if [[ $1 != 0 && -f "$work/server.log" ]]; then
        tail -100 "$work/server.log"
    fi
    rm -rf -- "$work"
}
trap 'cleanup $?' EXIT
cd "$work"
curl -fsSL --retry 3 https://github.com/neutrinolabs/xrdp/releases/download/v0.10.7/xrdp-0.10.7.tar.gz -o server.tgz
echo '0db1c3a492f4533708202b20232521e8d5654738afe4656d63a4da70c75cc896  server.tgz' | sha256sum -c -
tar -xzf server.tgz
prefix="$work/install"
(
    cd xrdp-0.10.7
    ./configure --prefix="$prefix" --with-systemdsystemunitdir=no
    make -j"$(nproc)"
    make install
)

unset RDP_PASSWORD RDP_INSECURE
umask 077
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=BloodRDP-Test-CA \
    -keyout ca.key -out ca.pem -addext basicConstraints=critical,CA:TRUE
openssl req -new -newkey rsa:2048 -nodes -subj /CN=127.0.0.1 -keyout server.key -out server.csr
printf '%s\n' 'subjectAltName=IP:127.0.0.1' 'extendedKeyUsage=serverAuth' 'basicConstraints=CA:FALSE' > extensions
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial \
    -days 1 -extfile extensions -out server.pem

ini="$prefix/etc/xrdp/xrdp.ini"
sed -i -e 's|^port=3389$|port=tcp://127.0.0.1:13389|' \
    -e "s|^runtime_user=.*|runtime_user=$(id -un)|" \
    -e "s|^runtime_group=.*|runtime_group=$(id -gn)|" \
    -e 's/^security_layer=.*/security_layer=tls/' \
    -e "s|^certificate=.*|certificate=$work/server.pem|" \
    -e "s|^key_file=.*|key_file=$work/server.key|" \
    -e "s|^LogFile=.*|LogFile=$work/server.log|" \
    -e 's/^EnableSyslog=.*/EnableSyslog=false/' "$ini"
grep -Fx 'port=tcp://127.0.0.1:13389' "$ini"
"$prefix/sbin/xrdp" --nodaemon --config "$ini" &
pid=$!
for i in {1..100}; do
    kill -0 "$pid"
    if ss -Hln4t 'sport = :13389' | grep -q '127.0.0.1:13389'; then break; fi
    sleep 0.1
done
capture() {
    timeout 75 env RDP_GRAPHICS=true "$viewer" --host 127.0.0.1 --port 13389 \
        --user test --no-nla --ca-file "$work/ca.pem" --width 1280 --height 720 "$@"
}
capture --screenshot gfx.ppm
grep -F 'client supports gfx protocol' server.log
capture --no-graphics --screenshot bitmap.ppm
test "$(grep -Fc 'client supports gfx protocol' server.log)" = 1
python3 - <<'PY'
from pathlib import Path
header = b"P6\n1280 720\n255\n"
for name in ("gfx.ppm", "bitmap.ppm"):
    data = Path(name).read_bytes()
    pixels = data[len(header):]
    if not data.startswith(header) or len(pixels) != 1280 * 720 * 3:
        raise SystemExit(f"{name}: invalid PPM")
    if pixels == pixels[:3] * (1280 * 720):
        raise SystemExit(f"{name}: blank frame")
PY
sha256sum gfx.ppm bitmap.ppm
cmp gfx.ppm bitmap.ppm
