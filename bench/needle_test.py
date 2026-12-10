"""工具调用 + 长文找暗号测试（任意 OpenAI 兼容服务）。
1. 给一个查天气的工具，看模型会不会正确发起工具调用；
2. 生成约 8 万 token 的笔记，正中间藏一句暗号，问它暗号是什么。
用法: python3 -I needle_test.py http://127.0.0.1:18900/v1
"""
import argparse
import json
import os
import random
import time
import urllib.request
from http.client import HTTPException


def discover_model(base_url, headers):
    request = urllib.request.Request(base_url + '/models', headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            model = json.load(response)['data'][0]['id']
    except (OSError, HTTPException, ValueError, KeyError, IndexError, TypeError):
        return 'qwen4'
    return model if isinstance(model, str) and model else 'qwen4'


def main():
    parser = argparse.ArgumentParser(description='测试工具调用和长文找暗号')
    parser.add_argument('base_url', help='OpenAI 兼容服务的基础 URL（含 /v1）')
    parser.add_argument('--api-key', default=os.getenv('OPENAI_API_KEY'), help='默认读取 OPENAI_API_KEY')
    parser.add_argument('--model', help='默认取 /models 返回的第一个 id，取不到时用 qwen4')
    parser.add_argument('--chars', type=int, default=126000, help='生成笔记的目标字符数（默认 126000）')
    args = parser.parse_args()
    base_url = args.base_url.rstrip('/')
    headers = {'Content-Type': 'application/json'}
    if args.api_key:
        headers['Authorization'] = 'Bearer ' + args.api_key
    model = args.model or discover_model(base_url, headers)

    def post(body, timeout=1800):
        req = urllib.request.Request(base_url + '/chat/completions', json.dumps(body).encode(), headers)
        with urllib.request.urlopen(req, timeout=timeout) as r: return json.load(r)
    # 1. 工具调用
    r = post({'model': model, 'max_tokens': 300, 'reasoning_effort': 'low',
              'messages': [{'role': 'user', 'content': '杭州现在天气怎么样？'}],
              'tools': [{'type': 'function', 'function': {'name': 'get_weather', 'description': '查询城市当前天气',
                         'parameters': {'type': 'object', 'properties': {'city': {'type': 'string'}}, 'required': ['city']}}}]})
    c = r['choices'][0]
    print('工具调用:', c['finish_reason'], json.dumps(c['message'].get('tool_calls'), ensure_ascii=False), flush=True)
    # 2. 长文找暗号，实际 token 数以返回的 usage 为准
    rnd = random.Random(42); cities = ['杭州','成都','西安','广州','南京','武汉','长沙','青岛','厦门','昆明']
    things = ['天气','交通','美食','历史','物价','公园','地铁','夜市','博物馆','方言']; s = []; i = 0
    while sum(len(x) for x in s) < args.chars:
        i += 1; s.append(f'第{i}条笔记：今天在{rnd.choice(cities)}留意了一下{rnd.choice(things)}，编号{rnd.randint(1000,9999)}，感觉和上次记录的第{rnd.randint(1,max(i,2))}条差不多，没有什么特别的变化。')
    s.insert(len(s)//2, '顺便记一下：仓库钥匙放在蓝色花盆底下，暗号是「青柠三十七」。')
    t0 = time.time()
    r = post({'model': model, 'max_tokens': 300, 'reasoning_effort': 'low',
              'messages': [{'role': 'user', 'content': '\n'.join(s) + '\n\n上面这堆笔记里藏了一个暗号，请直接告诉我暗号是什么，不用解释。'}]})
    ans = (r['choices'][0]['message'].get('content') or '').strip()
    print('长文:', r.get('usage'), f'总耗时 {time.time()-t0:.1f}s', '找到暗号' if '青柠三十七' in ans else '没找到', ans[:40], flush=True)


if __name__ == '__main__':
    main()
