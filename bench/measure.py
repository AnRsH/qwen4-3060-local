"""通用测速：对任意 OpenAI 兼容服务，用流式输出测「出第一个字的时间」和「写字速度」。
用法: python3 -I measure.py <base_url> [--api-key KEY]
例:   python3 -I measure.py http://127.0.0.1:18900/v1
测法: 先用一个问题预热，再用两个不同的问题测写字速度（避免缓存命中让数字偏乐观），
      最后读约 1.9 万 token 的长提示测读取速度。思考模式关闭，便于比较。"""
import argparse
import json
import os
import random
import time
import urllib.request
from http.client import HTTPException
from uuid import uuid4


def discover_model(base_url, headers):
    request = urllib.request.Request(base_url + '/models', headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            model = json.load(response)['data'][0]['id']
    except (OSError, HTTPException, ValueError, KeyError, IndexError, TypeError):
        return 'qwen4'
    return model if isinstance(model, str) and model else 'qwen4'


def stream(base_url, headers, model, prompt, max_tokens):
    messages = [{'role': 'user', 'content': prompt}]
    body = {'model': model, 'messages': messages, 'max_tokens': max_tokens, 'temperature': 0.7,
            'stream': True, 'stream_options': {'include_usage': True}, 'cache_prompt': False,
            # llama.cpp / Strata 识别以下扩展用法；OpenAI 官方接口可能忽略不识别的字段或拒绝请求。
            'reasoning_effort': 'off',
            'chat_template_kwargs': {'enable_thinking': False}}
    req = urllib.request.Request(base_url + '/chat/completions', json.dumps(body).encode(), headers)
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
    usage = usage or {}
    out_tok = usage.get('completion_tokens') or n
    details = usage.get('prompt_tokens_details') or {}
    prompt_tokens = usage.get('prompt_tokens')
    cached_tokens = details.get('cached_tokens')
    gen = (out_tok - 1) / (end - first) if first and end > first else 0
    return {'prompt_tokens': prompt_tokens if prompt_tokens is not None else '未提供',
            'cached_tokens': cached_tokens if cached_tokens is not None else '未提供',
            '输出token': out_tok, '首字秒': round((first or end) - t0, 2),
            '写字tok/s': round(gen, 1), '开头': text[:30].replace('\n', ' ')}

def long_doc(chars=24000):
    rnd = random.Random(7); cities = ['杭州','成都','西安','广州','南京','武汉','长沙','青岛','厦门','昆明']
    things = ['天气','交通','美食','历史','物价','公园','地铁','夜市','博物馆','方言']; s = []; i = 0
    while sum(len(x) for x in s) < chars:
        i += 1
        s.append(f'第{i}条笔记：在{rnd.choice(cities)}观察{rnd.choice(things)}，编号{rnd.randint(1000,9999)}，与第{rnd.randint(1,max(i,2))}条相比变化不大。')
    return f'运行编号 {uuid4()}\n' + '\n'.join(s) + '\n\n请用一句话概括上面的笔记。'


def main():
    parser = argparse.ArgumentParser(description='测量写字速度、首字延迟和长提示读取速度')
    parser.add_argument('base_url', help='OpenAI 兼容服务的基础 URL（含 /v1）')
    parser.add_argument('--api-key', default=os.getenv('OPENAI_API_KEY'), help='默认读取 OPENAI_API_KEY')
    parser.add_argument('--model', help='默认取 /models 返回的第一个 id，取不到时用 qwen4')
    parser.add_argument('--long-max-tokens', type=int, default=200, help='长提示的最大输出 token 数（默认 200）')
    args = parser.parse_args()
    base_url = args.base_url.rstrip('/')
    headers = {'Content-Type': 'application/json'}
    if args.api_key:
        headers['Authorization'] = 'Bearer ' + args.api_key
    model = args.model or discover_model(base_url, headers)

    def measure(prompt, max_tokens):
        return stream(base_url, headers, model, prompt, max_tokens)

    print('预热', measure('请写一段大约三百字的文字，介绍杭州西湖的四季景色。', 300), flush=True)
    for q in ['请用大约三百字解释光合作用的原理，以及它对地球生态的意义。',
              '写一个 Python 函数，判断一个字符串是不是回文，并附上三个测试用例和简要说明。']:
        print('短问题', measure(q, 300), flush=True)
    result = measure(long_doc(), args.long_max_tokens)
    if isinstance(result['prompt_tokens'], int) and result['首字秒'] > 0:
        result['读取tok/s'] = round(result['prompt_tokens'] / result['首字秒'], 1)
    print('长提示', result, flush=True)


if __name__ == '__main__':
    main()
