# TotalMix OSC 回送状态守护：监听 UDP 9001，把 AN1/2 推子值与 Mic2 48V 状态
# 写到 out/knob-state.txt，供 knob.lua 每次旋转/按下前读取。
# （Hammerspoon 的 UDP 回调拿不到含 \0 的二进制包，所以用这个小进程收包。）
import socket, struct, os, time

STATE_PATH = os.path.expanduser('~/muse-exec/out/knob-state.txt')
state = {'vol': '', 'phantom': '', 'bus': '', 'gain': ''}

def write_state():
    tmp = STATE_PATH + '.tmp'
    with open(tmp, 'w') as f:
        for k in ('vol', 'phantom', 'bus', 'gain'):
            f.write('%s=%s\n' % (k, state[k]))
    os.replace(tmp, STATE_PATH)

def parse(data):
    if data[:7] == b'#bundle':
        pos = 16
        while pos + 4 <= len(data):
            size = struct.unpack('>i', data[pos:pos+4])[0]; pos += 4
            parse(data[pos:pos+size]); pos += size
        return
    z = data.index(b'\x00'); addr = data[:z].decode('utf-8', 'replace')
    pos = (z + 4) // 4 * 4
    z2 = data.index(b'\x00', pos); tags = data[pos:z2].decode('utf-8', 'replace')
    pos = (z2 + 4) // 4 * 4
    if len(tags) < 2 or tags[1] != 'f':
        return
    val = struct.unpack('>f', data[pos:pos+4])[0]
    changed = False
    if addr == '/1/busOutput' and val == 1:
        state['bus'] = 'output'; changed = True
    elif addr == '/1/busInput' and val == 1:
        state['bus'] = 'input'; changed = True
    elif addr == '/1/volume1' and state['bus'] == 'output':
        state['vol'] = '%.6f' % val; changed = True
    elif addr == '/1/phantom/1/2':
        state['phantom'] = '%.0f' % val; changed = True
    elif addr == '/1/micgain2':
        state['gain'] = '%.6f' % val; changed = True
    if changed:
        write_state()

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', 9001))
write_state()
while True:
    try:
        data, _ = s.recvfrom(65535)
        parse(data)
    except Exception:
        time.sleep(0.1)
