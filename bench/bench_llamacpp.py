#!/usr/bin/env python3
"""llama.cpp 跑千问4 的提速参数组合测速。

每个组合：启动 llama-server → 记录空闲显存 → 短生成测速（跑两次取第二次）
→ 约 16K token 长提示读取测速 → 记录全程显存峰值和最低可用内存 → 关闭。
用法: python3 -I bench_llamacpp.py [组合名 ...]   不带参数跑全部
环境变量: LLAMA_DIR（llama-server 所在目录，默认 ~/llama.cpp）、QWEN4_HOME（默认 ~/qwen4）
测试期间请关掉其他占用显卡的程序。
"""
import json, os, random, signal, subprocess, sys, threading, time, urllib.request

ROOT = os.path.expanduser(os.environ.get('QWEN4_HOME', '~/qwen4'))
BIN = os.path.expanduser(os.environ.get('LLAMA_DIR', '~/llama.cpp'))
MODEL = ROOT + '/models/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf'
MMPROJ = ROOT + '/models/UD-IQ4_XS/mmproj-BF16.gguf'
THREADS = max(1, (os.cpu_count() or 1) // 2)
PORT = 18901
URL = f'http://127.0.0.1:{PORT}'
OUT = ROOT + '/bench-results/bench_llamacpp-' + time.strftime('%Y%m%d-%H%M%S')

COMMON = ['-m', MODEL, '--mmproj', MMPROJ, '-ngl', '999', '-ot', 'per_layer_token_embd=CPU',
          '--load-mode', 'mmap', '--lazy-mode', 'on', '-c', '131072', '-fa', 'on', '-np', '1',
          '--fit', 'off', '-t', str(THREADS), '--jinja', '--host', '127.0.0.1', '--port', str(PORT)]
KV8 = ['-ctk', 'q8_0', '-ctv', 'q8_0']
KV4 = ['-ctk', 'q4_0', '-ctv', 'q4_0']
MTP1 = ['--spec-type', 'draft-mtp', '--spec-draft-n-max', '1', '--spec-draft-n-ubatch', '32']
MTP2 = ['--spec-type', 'draft-mtp', '--spec-draft-n-max', '2', '--spec-draft-n-ubatch', '32']
UB = ['-b', '2048', '-ub', '1024']

CONFIGS = {
    'A-现状':            ['--n-cpu-moe', '30'] + KV8,
    'B-大批次':          ['--n-cpu-moe', '30'] + KV8 + UB,
    'C-MTP1':            ['--n-cpu-moe', '30'] + KV8 + MTP1,
    'D-MTP2':            ['--n-cpu-moe', '30'] + KV8 + MTP2,
    'E-全CPU+缓存4000':  ['--cpu-moe', '--moe-cache-mib', '4000'] + KV8,
    'F-E+cpu分担0.5':    ['--cpu-moe', '--moe-cache-mib', '4000', '--moe-cache-cpu-share', '0.5'] + KV8,
    'G-KV4+缓存5500':    ['--cpu-moe', '--moe-cache-mib', '5500'] + KV4,
    'H-缓存4000+大批次':  ['--cpu-moe', '--moe-cache-mib', '4000'] + KV8 + UB,
    'I-KV4+缓存5500+大批次': ['--cpu-moe', '--moe-cache-mib', '5500'] + KV4 + UB,
    'K-缓存5000+大批次':  ['--cpu-moe', '--moe-cache-mib', '5000'] + KV8 + UB,
    'M-缓存4000+超大批次': ['--cpu-moe', '--moe-cache-mib', '4000'] + KV8 + ['-b', '4096', '-ub', '2048'],
    'N-KV4+缓存5000+超大批次': ['--cpu-moe', '--moe-cache-mib', '5000'] + KV4 + ['-b', '4096', '-ub', '2048'],
    'P-推荐(KV4+缓存4500+超大批次)': ['--cpu-moe', '--moe-cache-mib', '4500'] + KV4 + ['-b', '4096', '-ub', '2048'],
}
if os.environ.get('EXTRA_CONFIGS'):
    CONFIGS.update(json.loads(os.environ['EXTRA_CONFIGS']))

GEN_PROMPT = '请写一段大约三百字的文字，介绍杭州西湖的四季景色。'
# 测速用的另外两个问题：和预热问题内容不同，更接近真实使用时专家缓存的命中情况
MEASURE_PROMPTS = ['请用大约三百字解释光合作用的原理，以及它对地球生态的意义。',
                   '写一个 Python 函数，判断一个字符串是不是回文，并附上三个测试用例和简要说明。']


def log(*a):
    line = ' '.join(str(x) for x in a)
    print(time.strftime('[%H:%M:%S] ') + line, flush=True)


def post(path, body, timeout=900):
    req = urllib.request.Request(URL + path, json.dumps(body).encode(), {'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def vram():
    try:
        out = subprocess.run(['nvidia-smi', '--query-gpu=memory.used', '--format=csv,noheader,nounits'],
                             capture_output=True, text=True, timeout=5).stdout
        return int(out.strip())
    except Exception:
        return 0


def mem_avail_mib():
    for line in open('/proc/meminfo'):
        if line.startswith('MemAvailable'):
            return int(line.split()[1]) // 1024
    return 0


class Watch(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.peak, self.min_avail, self.stop = 0, 10 ** 9, False

    def run(self):
        while not self.stop:
            self.peak = max(self.peak, vram())
            self.min_avail = min(self.min_avail, mem_avail_mib())
            time.sleep(0.5)


def build_long_prompt(target=16000):
    rnd = random.Random(7)
    cities = ['杭州', '成都', '西安', '广州', '南京', '武汉', '长沙', '青岛', '厦门', '昆明']
    things = ['天气', '交通', '美食', '历史', '物价', '公园', '地铁', '夜市', '博物馆', '方言']
    paras, i = [], 0
    while True:
        i += 1
        paras.append(f'第{i}条笔记：在{rnd.choice(cities)}观察{rnd.choice(things)}，编号{rnd.randint(1000, 9999)}，'
                     f'与第{rnd.randint(1, max(i, 2))}条相比变化不大。')
        if i % 300 == 0 and len(post('/tokenize', {'content': '\n'.join(paras)})['tokens']) >= target:
            return '\n'.join(paras) + '\n\n请用一句话概括上面的笔记。'


def wait_gpu_free(baseline, timeout=60):
    end = time.time() + timeout
    while time.time() < end and vram() > baseline + 300:
        time.sleep(1)


def run_config(name, extra, long_prompt_holder, baseline):
    res = {'组合': name, '线程数': THREADS, '参数': ' '.join(extra), '状态': '启动失败'}
    logf = open(f'{OUT}-{name}.log', 'w')
    env = dict(os.environ, LD_LIBRARY_PATH=BIN)
    proc = subprocess.Popen(['./llama-server'] + COMMON + extra, cwd=BIN, env=env, stdout=logf,
                            stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, start_new_session=True)
    watch = Watch(); watch.start()
    try:
        t0 = time.time()
        while time.time() - t0 < 240:
            if proc.poll() is not None:
                return res
            try:
                with urllib.request.urlopen(URL + '/health', timeout=2) as r:
                    if r.status == 200:
                        break
            except Exception:
                pass
            time.sleep(1)
        else:
            res['状态'] = '启动超时'
            return res
        res['启动秒'] = round(time.time() - t0, 1)
        time.sleep(2)
        res['空闲显存'] = vram()
        if long_prompt_holder[0] is None:
            long_prompt_holder[0] = build_long_prompt()
        res['状态'] = '生成失败'
        def gen(text):
            return post('/v1/chat/completions', {'messages': [{'role': 'user', 'content': text}],
                                                 'max_tokens': 300, 'temperature': 0.7,
                                                 'reasoning_effort': 'off', 'cache_prompt': False})['timings']
        gen(GEN_PROMPT)  # 预热
        speeds = [gen(q)['predicted_per_second'] for q in MEASURE_PROMPTS]
        res['写字tok/s'] = round(sum(speeds) / len(speeds), 1)
        res['写字明细'] = [round(x, 1) for x in speeds]
        res['状态'] = '长提示失败'
        p = post('/completion', {'prompt': long_prompt_holder[0], 'n_predict': 200, 'cache_prompt': False})
        res['长提示token'] = p['timings']['prompt_n']
        res['读取tok/s'] = round(p['timings']['prompt_per_second'], 1)
        res['长提示后写字tok/s'] = round(p['timings']['predicted_per_second'], 1)
        res['状态'] = 'ok'
        return res
    except Exception as exc:
        res['错误'] = f'{type(exc).__name__}: {exc}'[:200]
        return res
    finally:
        watch.stop = True; watch.join()
        res['显存峰值'] = watch.peak
        res['最低可用内存MiB'] = watch.min_avail
        try:
            os.killpg(proc.pid, signal.SIGTERM)
            proc.wait(30)
        except Exception:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except Exception:
                pass
        logf.close()
        wait_gpu_free(baseline)


def main():
    names = sys.argv[1:] or list(CONFIGS)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    baseline = vram()
    holder = [None]
    results = []
    with open(OUT + '.jsonl', 'w') as out:
        for n in names:
            log('==', n, '==')
            r = run_config(n, CONFIGS[n], holder, baseline)
            log(json.dumps(r, ensure_ascii=False))
            out.write(json.dumps(r, ensure_ascii=False) + '\n'); out.flush()
            results.append(r)
    log('全部完成，结果:', OUT + '.jsonl')
    return 0


if __name__ == '__main__':
    sys.exit(main())
