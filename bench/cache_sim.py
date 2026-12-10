"""模拟 agent 工具（例如 DeepSeek Harness）：约 9.9 万 token 的主对话和约 4.7 万 token 的支线请求（压缩/审查）交替，
看主对话每一步能不能复用对话缓存（cached 接近 prompt 就是复用上了）。可用内存读自 /proc/meminfo，只在 Linux 上有，其他系统记为 -1。
用法: python3 -I cache_sim.py http://127.0.0.1:18900/v1 [轮数，默认 4]
"""
import json
import random
import sys
import time
import urllib.request

BASE = sys.argv[1].rstrip('/')
ROUNDS = int(sys.argv[2]) if len(sys.argv) > 2 else 4
TOPICS = ['仓库盘点', '设备巡检', '会议纪要', '客户回访', '项目周报', '值班日志', '采购记录', '培训笔记']


def filler(chars, seed):
    rnd = random.Random(seed)
    out, n = [], 0
    while n < chars:
        t = rnd.choice(TOPICS)
        line = f'{t}第{rnd.randint(1, 9999)}条：编号{rnd.randint(100000, 999999)}，状态{rnd.choice(["正常", "待处理", "已完成", "延期"])}，负责人{rnd.choice("甲乙丙丁戊己庚辛")}，备注{rnd.randint(1, 99)}项。\n'
        out.append(line)
        n += len(line)
    return ''.join(out)


def mem_avail():
    try:
        with open('/proc/meminfo') as f:
            for line in f:
                if line.startswith('MemAvailable'):
                    return int(line.split()[1]) // 1024
    except OSError:
        pass
    return -1  # 非 Linux（如 Windows）读不到，记为 -1


def chat(messages, max_tokens):
    body = {'messages': messages, 'max_tokens': max_tokens, 'temperature': 0.2}
    req = urllib.request.Request(BASE + '/chat/completions', json.dumps(body).encode(), {'Content-Type': 'application/json'})
    t = time.time()
    with urllib.request.urlopen(req, timeout=1200) as r:
        d = json.load(r)
    usage = d.get('usage', {})
    cached = (usage.get('prompt_tokens_details') or {}).get('cached_tokens')
    return d['choices'][0]['message'].get('content') or '', usage.get('prompt_tokens'), cached, time.time() - t


tag = f'{random.getrandbits(40):x}'
main = [{'role': 'system', 'content': f'会话 {tag}。你是记录分析助手，回答尽量简短。'},
        {'role': 'user', 'content': '下面是记录：\n' + filler(128000, 'main' + tag) + '\n请用一句话说你看到了几类记录。'}]
side_doc = '请压缩下面的对话摘要，只回答"好"。\n' + filler(61000, 'side' + tag)

print(f'开始 {time.strftime("%H:%M:%S")} 可用内存 {mem_avail()} MiB', flush=True)
for i in range(1, ROUNDS + 1):
    reply, pt, cached, sec = chat(main, 80)
    print(f'主对话 第{i}步 prompt={pt} cached={cached} 用时={sec:.1f}s 可用内存={mem_avail()}MiB', flush=True)
    main += [{'role': 'assistant', 'content': reply}, {'role': 'user', 'content': f'第{i + 1}步：再补一句，哪类记录最多？'}]
    _, pt, cached, sec = chat([{'role': 'user', 'content': side_doc + f'\n（第{i}次检查）'}], 10)
    print(f'支线     第{i}次 prompt={pt} cached={cached} 用时={sec:.1f}s 可用内存={mem_avail()}MiB', flush=True)
print(f'结束 {time.strftime("%H:%M:%S")}', flush=True)
