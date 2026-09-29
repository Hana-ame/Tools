#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""bili-subtitle.py — 用 B 站登录 cookie 取视频字幕（含 AI 自动字幕），合并成可读 SRT / TXT。

为什么需要 cookie + fourk：不带登录态调 /x/player/wbi/v2 时 subtitle.subtitles 恒为空；
带 SESSDATA 并追加 fourk=1 后，AI 自动字幕（ai-zh 及多语言机翻）才会返回。

用法:
  bili-subtitle.py --list  BV1xxxxxxxx              # 看有哪些语言
  bili-subtitle.py BV1xxxxxxxx                       # 默认 ai-zh，输出合并后的纯文本
  bili-subtitle.py --format srt --out /tmp/a.srt BV1xxxxxxxx
  bili-subtitle.py --lang ai-en --format txt BV1xxxxxxxx
  bili-subtitle.py --lang all --format txt BV1xxxxxxxx
  bili-subtitle.py --all-episodes --out /tmp/dir BV1xxxxxxxx   # 整个 B 站合集
  bili-subtitle.py "https://www.bilibili.com/video/BV1xxxxxxxx?spm_id_from=..."

cookie 来源（必须提供，按优先级）:
  --cookie FILE  >  环境变量 $BILI_COOKIE_FILE  >  ~/Downloads/cookies*（取 mtime 最新）
  兼容两种格式：Netscape cookie jar（curl.haxx.se/rfc/cookie_spec.html），
  或单行原始 cookie 串 "SESSDATA=...; DedeUserID=...; ..."

关键 cookie: SESSDATA / DedeUserID / DedeUserID__ckMd5 / bili_jct / buvid3

退出码: 0 成功 / 1 用法错 / 2 视频无字幕 / 3 API 错误(可重试) / 4 cookie 缺失或登录态失效
        5 视频不存在或已删除(永久错误，勿重试) / 6 无请求的语言(可换语言重试)

语言回退: --lang ai-zh 取不到时，按 --fallback 列表（默认 zh-Hans > zh-CN > zh > zh-Hant
          > ai-zh-CN）在同一次接口响应内改取人工字幕，不额外发请求；--no-fallback 关闭。
安全: 脚本只把 cookie 值读进本进程内存并作为请求头发出，从不打印其内容；
      日志里只出现 cookie 名字与计数。
"""

import argparse
import glob
import hashlib
import json
import os
import re
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = 'https://api.bilibili.com'
UA = ('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36')
CTX = ssl.create_default_context()
DEFAULT_LANG = 'ai-zh'

# 退出码
# 0-4 语义固定（向后兼容）；5/6 为细分新增：
#   E_DEAD  = 视频不存在/已删除，永久错误，重试无意义
#   E_NOLANG = 无请求的语言，可换语言（--fallback）重试
OK, E_USAGE, E_NOSUB, E_API, E_COOKIE = 0, 1, 2, 3, 4
E_DEAD, E_NOLANG = 5, 6

# view 接口中判定为"视频不存在"的 code（重试无意义）
DEAD_CODES = {-404, -400, -403}

# ai-zh 取不到时的回退语言，按优先级；人工字幕（zh-Hans）优先于机翻
FALLBACK_LANGS = ['zh-Hans', 'zh-CN', 'zh', 'zh-Hant', 'ai-zh-CN']


# ---------------------------------------------------------------- cookie

def load_cookie_header(path, domain_pat='bili'):
    """读 cookie 文件，返回 (header_string, name_list, skipped_count)。值不打印。

    Netscape jar 往往含全浏览器上千条 cookie，必须按域名过滤——整份 jar 全量发送
    会让请求头过大并触发风控（实测 1720 项全量发送时字幕接口返回空列表）。
    原始串格式无域名信息，skipped_count 恒为 0。
    """
    with open(path, encoding='utf-8', errors='replace') as fh:
        raw = fh.read()

    if '\t' not in raw:                      # 原始 "a=b; c=d" 串
        pairs = [p.strip() for p in raw.replace('\n', ';').split(';') if '=' in p]
        names = [p.split('=', 1)[0].strip() for p in pairs]
        return '; '.join(pairs), names, 0

    picked, seen, skipped = [], set(), 0
    now = int(time.time())
    for line in raw.splitlines():
        if not line.strip() or line.startswith('#'):
            continue
        parts = line.rstrip('\n').split('\t')
        if len(parts) < 7:
            continue
        dom, _inc, _p, _sec, exp, name, val = parts[:7]
        if domain_pat not in dom:            # 只带本站 cookie
            skipped += 1
            continue
        try:
            if exp not in ('0', '') and int(exp) < now:
                continue                     # 已过期的不带走
        except ValueError:
            continue
        if name in seen:                     # 同名取第一条（多行重复很常见）
            continue
        seen.add(name)
        picked.append(f'{name}={val}')
    return '; '.join(picked), sorted(seen), skipped


def find_cookie_file(explicit):
    """--cookie > $BILI_COOKIE_FILE > ~/Downloads/cookies* 最新者。"""
    if explicit:
        p = os.path.expanduser(explicit)
        return p if os.path.isfile(p) else None
    env = os.environ.get('BILI_COOKIE_FILE')
    if env:
        p = os.path.expanduser(env)
        if os.path.isfile(p):
            return p
    cands = sorted(glob.glob(os.path.expanduser('~/Downloads/cookies*')),
                   key=os.path.getmtime, reverse=True)
    return cands[0] if cands else None


# ---------------------------------------------------------------- http

class Bili:
    def __init__(self, cookie_header, verbose=None):
        self.cookie = cookie_header
        self.vlog = verbose or (lambda *a: None)
        self.img_key = self.sub_key = None

    def _req(self, url, headers=None):
        h = {
            'User-Agent': UA,
            'Cookie': self.cookie,
            'Referer': 'https://www.bilibili.com/',
            'Origin': 'https://www.bilibili.com',
            'Accept': 'application/json, text/plain, */*',
            'Accept-Language': 'zh-CN,zh;q=0.9',
        }
        if headers:
            h.update(headers)
        last = None
        for attempt in range(2):
            try:
                with urllib.request.urlopen(
                        urllib.request.Request(url, headers=h), context=CTX, timeout=30) as r:
                    body = r.read().decode('utf-8', 'replace')
                    try:
                        return json.loads(body)
                    except json.JSONDecodeError:
                        return {'code': -1, 'message': 'non-json response', 'raw_head': body[:120]}
            except urllib.error.HTTPError as e:
                last = {'code': -1, 'message': f'HTTP {e.code} {e.reason}'}
            except (urllib.error.URLError, TimeoutError, OSError) as e:
                last = {'code': -1, 'message': f'network: {e}'}
            time.sleep(1.0 + attempt)
        return last

    def wbi_keys(self):
        """取 wbi img/sub key，用于 wbi 接口签名。"""
        d = self._req(f'{API}/x/web-interface/nav')
        data = d.get('data') or {}
        wbi = data.get('wbi_img') or {}
        m_img = re.search(r'([^/\s]+)\.\w+', wbi.get('img_url', ''))
        m_sub = re.search(r'([^/\s]+)\.\w+', wbi.get('sub_url', ''))
        if not (m_img and m_sub):
            return None, None, d.get('code'), d.get('message')
        self.img_key = m_img.group(1)
        self.sub_key = m_sub.group(1)
        return self.img_key, self.sub_key, data.get('isLogin'), d.get('code')

    def sign(self, params):
        base = (self.img_key + self.sub_key)[:32]
        mixed = hashlib.sha1(''.join(sorted(base)).encode()).hexdigest()
        params = dict(params)
        params['wts'] = int(time.time())
        qs = urllib.parse.urlencode(sorted(params.items()))
        params['w_rid'] = hashlib.sha1((qs + mixed).encode()).hexdigest()
        return urllib.parse.urlencode(sorted(params.items()))

    def view(self, bvid=None, aid=None):
        q = {'bvid': bvid} if bvid else {'aid': aid}
        return self._req(f'{API}/x/web-interface/view?' + urllib.parse.urlencode(q))

    def subtitles(self, bvid, cid, aid, fourk=1):
        params = {'bvid': bvid, 'cid': cid, 'aid': aid,
                  'fourk': fourk, 'fnval': 4048, 'fnver': 0}
        return self._req(f'{API}/x/player/wbi/v2?' + self.sign(params))

    def fetch_subtitle_json(self, url):
        if not url.startswith('http'):
            url = 'https:' + url
        return self._req(url, headers={'Referer': 'https://www.bilibili.com/'})


# ---------------------------------------------------------------- parse

def parse_target(target):
    """接受 BV 号 / av 号 / 纯数字 aid / 完整 URL，返回 (bvid, aid)。"""
    t = target.strip()
    m = re.search(r'[Bb][Vv]([0-9A-Za-z]{10})', t)
    if m:
        return 'BV' + m.group(1), None
    m = re.search(r'[Aa][Vv]?(\d{4,})', t)
    if m:
        return None, int(m.group(1))
    raise ValueError(f'无法解析目标（期望 BV 号、av 号或视频 URL）: {target!r}')


def episode_list(view_data):
    """整个 B 站合集的分集列表 [(aid, cid, title, duration)]。"""
    season = view_data.get('ugc_season')
    if not season:
        return []
    out = []
    for sec in season.get('sections') or []:
        for ep in sec.get('episodes') or []:
            out.append((ep.get('aid'), ep.get('cid'), ep.get('title'), ep.get('duration')))
    return out


# ---------------------------------------------------------------- merge

def merge_fragments(frags, gap=0.35, maxlen=42, maxdur=9.0):
    """把 AI 字幕的短碎片合并成可读句段。

    B 站 AI 字幕碎片彼此时间轴连续（from ≈ 上一段 to），直接输出会碎成一行两三个字。
    合并规则：连续就并；一旦 间隔≥gap 秒、累计字符>maxlen、或单段时长≥maxdur 秒 就断句。
    """
    out, cur = [], None
    for f in frags:
        frm, to = f.get('from'), f.get('to')
        txt = (f.get('content') or '').strip()
        if frm is None or to is None or not txt:
            continue
        if cur is None:
            cur = {'from': frm, 'to': to, 'text': txt}
            continue
        if (frm - cur['to'] >= gap or len(cur['text']) + len(txt) > maxlen
                or to - cur['from'] >= maxdur):
            out.append(cur)
            cur = {'from': frm, 'to': to, 'text': txt}
        else:
            cur['to'] = max(cur['to'], to)
            cur['text'] += txt
    if cur:
        out.append(cur)
    return out


def seg_text(seg):
    """兼容两种片段形态：合并后是 text，原始碎片是 content。"""
    return seg.get('text') or seg.get('content') or ''


def fmt_ts(sec):
    ms = int(round(sec * 1000))
    h, ms = divmod(ms, 3600_000)
    m, ms = divmod(ms, 60_000)
    s, ms = divmod(ms, 1000)
    return f'{h:02d}:{m:02d}:{s:02d},{ms:03d}'


def to_srt(segs):
    return '\n'.join(
        f'{i}\n{fmt_ts(s["from"])} --> {fmt_ts(s["to"])}\n{seg_text(s)}\n'
        for i, s in enumerate(segs, 1)) + '\n'


def to_txt(segs):
    return '\n'.join(seg_text(s) for s in segs) + '\n'


# ---------------------------------------------------------------- main

def build_parser():
    p = argparse.ArgumentParser(
        description='用 B 站 cookie 取视频字幕（含 AI 自动字幕）并合并成可读文本',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog='退出码: 0 成功 / 1 用法错 / 2 无字幕 / 3 API错误(可重试) / 4 cookie问题\n'
               '        5 视频不存在或已删除(永久，勿重试) / 6 无请求的语言(可换语言重试)')
    p.add_argument('target', help='BV 号 / av 号 / 视频 URL')
    p.add_argument('--cookie', help='cookie 文件路径（Netscape jar 或原始 cookie 串）')
    p.add_argument('--lang', default=DEFAULT_LANG,
                   help=f'字幕语言，默认 {DEFAULT_LANG}；ai-en/ai-ja/ai-es/ai-ar/ai-pt；all 取全部')
    p.add_argument('--fallback', nargs='*', default=list(FALLBACK_LANGS), metavar='LANG',
                   help=f'--lang 取不到时的回退语言，按顺序尝试；默认 {FALLBACK_LANGS}。'
                        f'单独 --fallback（不给值）传空列表即关闭；也可用 --no-fallback')
    p.add_argument('--format', choices=['txt', 'srt', 'json'], default='txt')
    p.add_argument('--out', help='输出文件；--all-episodes 时可给目录')
    p.add_argument('--list', action='store_true', help='只列出可用字幕语言')
    p.add_argument('--all-episodes', action='store_true', help='遍历整个 B 站合集')
    p.add_argument('--gap', type=float, default=0.35, help='断句时间间隔秒数（默认 0.35）')
    p.add_argument('--maxlen', type=int, default=42, help='单句段最大字符数（默认 42）')
    p.add_argument('--maxdur', type=float, default=9.0, help='单句段最大时长秒（默认 9）')
    p.add_argument('--no-merge', action='store_true', help='不做合并，按碎片原样输出')
    p.add_argument('--no-fallback', action='store_true',
                   help='关闭语言回退，只取 --lang 指定的语言')
    p.add_argument('--quiet', action='store_true', help='不在 stderr 打印进度')
    return p


def vprint(args, *a):
    if not args.quiet:
        print(*a, file=sys.stderr)


def die(code, msg):
    print(f'bili-subtitle: {msg}', file=sys.stderr)
    sys.exit(code)


def get_subtitles_for_episode(cli, aid, cid, bvid, args, verbose=True, want=None):
    """返回 ({lan: [fragments]}, err, reason)。

    reason: None（成功/无字幕）| 'api'（接口错误，可重试）| 'nolang'（无此语言，可换语言）
    want:   目标语言，缺省用 args.lang；--lang all 与 fallback 时显式传入
    """
    want = want or args.lang
    r = cli.subtitles(bvid, cid, aid, fourk=1)
    if r.get('code') != 0:
        return None, f'player API code={r.get("code")} msg={r.get("message")}', 'api'
    subs = (r.get('data') or {}).get('subtitle', {}).get('subtitles') or []
    if not subs:
        return None, None, None                     # 无字幕，非错误
    picked = subs if want == 'all' else [s for s in subs if s.get('lan') == want]
    # --fallback：目标语言不可用时按优先级改取其他语言（复用本次响应，不额外请求）
    if not picked and getattr(args, 'fallback', None):
        by_lan = {s.get('lan'): s for s in subs}
        avail = ','.join(by_lan)
        for fb in args.fallback:
            if fb in by_lan:
                picked = [by_lan[fb]]
                vprint(args, f'  ↩ 回退语言：{want!r} 不可用 → {fb!r}（可用: {avail}）')
                break
    if not picked:
        avail = ','.join(s.get('lan', '?') for s in subs)
        return None, f'未找到语言 {want!r}（该视频有: {avail}）', 'nolang'
    result = {}
    for s in picked:
        url = s.get('subtitle_url') or ''
        if not url:
            continue
        body = cli.fetch_subtitle_json(url)
        frags = body.get('subtitle') or body.get('body') or []
        if frags:
            result[s.get('lan', '?')] = frags
            vprint(args, f'  {s.get("lan"):<8} {len(frags):>4} 碎片  ({s.get("lan_doc") or ""})')
    return (result or None), None, None


def main():
    args = build_parser().parse_args()
    if args.no_fallback:
        args.fallback = []

    cookie_path = find_cookie_file(args.cookie)
    if not cookie_path:
        die(E_COOKIE, '未找到 cookie 文件。用 --cookie 指定，或把文件放到 ~/Downloads/cookies*')
    try:
        cookie_header, names, skipped = load_cookie_header(cookie_path)
    except OSError as e:
        die(E_COOKIE, f'cookie 文件不可读: {e}')
    if not cookie_header:
        die(E_COOKIE, f'{cookie_path} 里没有 .bilibili.com 的 cookie'
                      + (f'（跳过 {skipped} 条其他域名）' if skipped else ''))
    missing = [c for c in ('SESSDATA', 'DedeUserID') if c not in names]
    if missing:
        die(E_COOKIE, f'{cookie_path} 缺少登录 cookie: {", ".join(missing)}'
                      f'（该域名下共 {len(names)} 个 cookie，需重新导出）')
    vprint(args, f'[cookie] {cookie_path}  {len(names)} 项'
                 f'（含 SESSDATA/DedeUserID，跳过 {skipped} 条其他域名）')

    try:
        bvid, aid = parse_target(args.target)
    except ValueError as e:
        die(E_USAGE, str(e))

    cli = Bili(cookie_header, vprint)
    img, sub, is_login, nav_code = cli.wbi_keys()
    if not img:
        die(E_API, f'wbi key 获取失败 code={nav_code}')
    if not is_login:
        die(E_COOKIE, f'登录态失效（isLogin=false, nav code={nav_code}），SESSDATA 可能已过期')
    vprint(args, '[nav] isLogin=True  wbi keys ok')

    def pull(target_aid, label='', target_bvid=None):
        """拉一个视频的字幕并写盘/打印。返回退出码。"""
        v = cli.view(bvid=target_bvid) if target_bvid else cli.view(aid=target_aid)
        if v.get('code') != 0:
            code = v.get('code')
            vprint(args, f'[ERR] {label} view code={code} {v.get("message")}')
            # -404/-400/-403：视频不存在/已删除/被隐藏，永久错误，重试无意义
            return E_DEAD if code in DEAD_CODES else E_API
        vd = v['data']
        vprint(args, f'[view] {label}{vd["title"][:50]}  aid={vd["aid"]} cid={vd["cid"]} '
                     f'dur={vd["duration"]}s')
        got, err, reason = get_subtitles_for_episode(cli, vd['aid'], vd['cid'], vd['bvid'], args)
        if got is None:
            if err:
                vprint(args, f'[ERR] {label} {err}')
                return E_NOLANG if reason == 'nolang' else E_API
            vprint(args, f'[warn] {label} 该视频无字幕（可能 UP 主未开 AI 字幕，'
                         f'或视频过短/被限制）')
            return E_NOSUB
        any_out = False
        for lan, frags in got.items():
            # 默认合并碎片成句段；--no-merge 时按原碎片输出（txt/srt 同样走这条）
            units = frags if args.no_merge else merge_fragments(
                frags, gap=args.gap, maxlen=args.maxlen, maxdur=args.maxdur)
            if args.format == 'json':
                payload = json.dumps({'lang': lan, 'segments': units,
                                      'merged': not args.no_merge},
                                     ensure_ascii=False, indent=2) + '\n'
            elif args.format == 'srt':
                payload = to_srt(units)
            else:
                payload = to_txt(units)
            if args.out:
                if args.all_episodes:
                    os.makedirs(args.out, exist_ok=True)
                    safe = re.sub(r'[^0-9A-Za-z\u4e00-\u9fff_-]+', '-', vd['title'])[:40].strip('-')
                    path = os.path.join(args.out, f'{safe}.{lan}.{args.format}')
                else:
                    path = args.out
                with open(path, 'w', encoding='utf-8') as fh:
                    fh.write(payload)
                vprint(args, f'[write] {path}')
            else:
                if len(got) > 1:
                    print(f'\n===== {lan} =====')
                sys.stdout.write(payload)
            any_out = True
        return OK if any_out else E_NOSUB

    # --list
    if args.list:
        r = cli.view(bvid=bvid) if bvid else cli.view(aid=aid)
        if r.get('code') != 0:
            code = r.get('code')
            die(E_DEAD if code in DEAD_CODES else E_API,
                f'view code={code} {r.get("message")}')
        vd = r['data']
        got, err, reason = get_subtitles_for_episode(cli, vd['aid'], vd['cid'], vd['bvid'],
                                             argparse.Namespace(**{**vars(args), 'lang': 'all'}),
                                             verbose=True)
        if got is None:
            die(E_NOSUB if not err else (E_NOLANG if reason == 'nolang' else E_API),
                err or '该视频无字幕')
        print(f'{vd["bvid"]}  {vd["title"]}')
        for lan, frags in got.items():
            print(f'  {lan:<8} {len(frags):>5} 碎片  {fmt_ts(frags[-1]["to"])}')
        return OK if got else E_NOSUB

    if args.all_episodes:
        v = cli.view(bvid=bvid) if bvid else cli.view(aid=aid)
        if v.get('code') != 0:
            code = v.get('code')
            die(E_DEAD if code in DEAD_CODES else E_API,
                f'view code={code} {v.get("message")}')
        eps = episode_list(v['data'])
        if not eps:
            die(E_USAGE, '该视频不属于任何 B 站合集（无 ugc_season）')
        vprint(args, f'[season] {len(eps)} 集')
        codes = []
        for i, (ep_aid, _cid, ep_title, _dur) in enumerate(eps, 1):
            vprint(args, f'({i}/{len(eps)}) {ep_title}')
            codes.append(pull(ep_aid, label=f'[{i}/{len(eps)}] '))
        bad = [c for c in codes if c != OK]
        return E_NOSUB if bad and set(bad) == {E_NOSUB} else (OK if not bad else bad[0])

    return pull(aid, label='', target_bvid=bvid)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        die(130, 'interrupted')
