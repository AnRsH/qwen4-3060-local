"""通用测速：对任意 OpenAI 兼容服务，用流式输出测「出第一个字的时间」和「写字速度」。
用法: python3 -I measure.py <base_url> [api_key]
例:   python3 -I measure.py http://127.0.0.1:18900/v1
测法: 先用一个问题预热，再用两个不同的问题测写字速度（避免缓存命中让数字偏乐观），
      最后读约 1.9 万 token 的长提示测读取速度。思考模式关闭，便于比较。"""
import json, random, sys, time, urllib.request
BASE = sys.argv[1].rstrip('/'); KEY = sys.argv[2] if len(sys.argv) > 2 else ''

def stream(messages, max_tokens):
    body = {'model': 'qwen4', 'messages': messages, 'max_tokens': max_tokens, 'temperature': 0.7,
            'stream': True, 'stream_options': {'include_usage': True}, 'reasoning_effort': 'off',
            'chat_template_kwargs': {'enable_thinking': False}}
    h = {'Content-Type': 'application/json'}
    if KEY: h['Authorization'] = 'Bearer ' + KEY
    req = urllib.request.Request(BASE + '/chat/completions', json.dumps(body).encode(), h)
    t0 = time.time(); first = None; n = 0; usage = None; text = ''
    with urllib.request.urlopen(req, timeout=1800) as r:
        for raw in r:
            line = raw.decode('utf-8', 'replace').strip()
            if not line.startswith('data:') or line == 'data: [DONE]': continue
            d = json.loads(line[5:])
            if d.get('usage'): usage = d['usage']
            for c in d.get('choices', []):
                delta = c.get('delta', {})
                piece = (delta.get('content') or '') + (delta.get('reasoning_content') or '')
                if piece:
                    if first is None: first = time.time()
                    n += 1; text += piece
    end = time.time()
    out_tok = (usage or {}).get('completion_tokens') or n
    in_tok = (usage or {}).get('prompt_tokens')
    gen = (out_tok - 1) / (end - first) if first and end > first else 0
    return {'输入token': in_tok, '输出token': out_tok, '首字秒': round((first or end) - t0, 2),
            '写字tok/s': round(gen, 1), '开头': text[:30].replace('\n', ' ')}

def long_doc(chars=24000):
    rnd = random.Random(7); cities = ['杭州','成都','西安','广州','南京','武汉','长沙','青岛','厦门','昆明']
    things = ['天气','交通','美食','历史','物价','公园','地铁','夜市','博物馆','方言']; s = []; i = 0
    while sum(len(x) for x in s) < chars:
        i += 1
        s.append(f'第{i}条笔记：在{rnd.choice(cities)}观察{rnd.choice(things)}，编号{rnd.randint(1000,9999)}，与第{rnd.randint(1,max(i,2))}条相比变化不大。')
    return '\n'.join(s) + '\n\n请用一句话概括上面的笔记。'

u = lambda t: [{'role': 'user', 'content': t}]
print('预热', stream(u('请写一段大约三百字的文字，介绍杭州西湖的四季景色。'), 300), flush=True)
for q in ['请用大约三百字解释光合作用的原理，以及它对地球生态的意义。',
          '写一个 Python 函数，判断一个字符串是不是回文，并附上三个测试用例和简要说明。']:
    print('短问题', stream(u(q), 300), flush=True)
r = stream(u(long_doc()), 64)
if r['输入token']: r['读取tok/s'] = round(r['输入token'] / r['首字秒'], 1)
print('长提示', r, flush=True)
