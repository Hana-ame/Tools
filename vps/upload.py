#!/usr/bin/env python3
"""
Unified file upload tool.
- Files: upload directly, or --gzip for text files
- Directories: always tar.gz
- Everything auto-posts to Board 666 (可用 --no-post 跳过)
- Gzipped files always get a preview link
- .md files get a markdown-parser preview link (gzipped or not)
- --r2 / --r2-prefix=DIR: 改走 Cloudflare R2 桶 bak（S3 API，经 rclone），不再上传到
  upload.moonchan.xyz 图床；返回 https://bak.moonchan.xyz/<prefix>/<UTC date>/<name>
  （2026-11-19 加，vps 每日 reboot 日志上传用；不带 --r2 时行为不变）
"""
import sys
import os
import gzip
import urllib.parse
import requests
import tempfile
import time
import mimetypes
import subprocess

UPLOAD_URL = "https://upload.moonchan.xyz/api/upload"
GZIP_VIEWER = "https://upload.moonchan.xyz/api/01LLWEUU6EH4YQ7VRRARGY2OBPF4DCG7FL/code_page.html"
MD_PARSER_BASE = "https://page.moonchan.xyz/?url="

# --- R2/S3 后端（--r2）---
# 环境变量可覆盖：UPLOAD_R2_REMOTE=r2:bak / UPLOAD_R2_PUBLIC_BASE=https://bak.moonchan.xyz / RCLONE_BIN=rclone
R2_REMOTE = os.environ.get("UPLOAD_R2_REMOTE", "r2:bak")
R2_PUBLIC_BASE = os.environ.get("UPLOAD_R2_PUBLIC_BASE", "https://bak.moonchan.xyz").rstrip("/")
RCLONE_BIN = os.environ.get("RCLONE_BIN", "rclone")
R2_PREFIX = None        # --r2 / --r2-prefix=DIR 打开；None = 原图床行为
SKIP_BOARD_POST = False  # --no-post

MOONCHAN_BASE = "https://vps.moonchan.xyz/api/v2/"
BOARD_666_BID = 666
SKILLS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COOKIE_FILE = os.path.join(SKILLS_DIR, "..", "moonchan-forum", "scripts", "moonchan_cookies.txt")

TEXT_EXTENSIONS = {
    ".txt", ".md", ".csv", ".log", ".json", ".xml", ".yaml", ".yml", ".html", ".htm",
    ".css", ".scss", ".sass", ".less", ".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx",
    ".py", ".pyi", ".sh", ".bash", ".zsh", ".fish", ".conf", ".ini", ".cfg", ".toml",
    ".env", ".sql", ".rb", ".php", ".java", ".c", ".cpp", ".cc", ".cxx", ".h", ".hpp",
    ".hxx", ".rs", ".go", ".swift", ".kt", ".kts", ".r", ".lua", ".pl", ".pm",
    ".scala", ".sc", ".clj", ".cljs", ".edn", ".dart", ".erl", ".ex", ".exs",
    ".hs", ".ml", ".mli", ".fs", ".fsx", ".ps1", ".bat", ".cmd", ".make", ".mk",
    ".cmake", ".diff", ".patch", ".rst", ".tex", ".bib", ".svg", ".vue", ".svelte",
    ".astro", ".graphql", ".gql", ".proto", ".tf", ".tfvars", ".dockerfile",
    ".gitignore", ".gitattributes", ".nfo", ".out",
}


def is_text_file(filepath):
    ext = os.path.splitext(filepath)[1].lower()
    return ext in TEXT_EXTENSIONS


def get_moonchan_session():
    session = requests.Session()
    if os.path.exists(COOKIE_FILE):
        try:
            import pickle
            with open(COOKIE_FILE, 'rb') as f:
                session.cookies.update(pickle.load(f))
            return session
        except Exception:
            pass
    try:
        r = session.get(MOONCHAN_BASE + "cookie", timeout=10)
        r.raise_for_status()
        import pickle
        os.makedirs(os.path.dirname(COOKIE_FILE), exist_ok=True)
        with open(COOKIE_FILE, 'wb') as f:
            pickle.dump(session.cookies, f)
    except Exception as e:
        print(f"Warning: cookie error: {e}")
    return session


def upload_bytes_r2(data, filename):
    """Upload raw bytes to the Cloudflare R2 bucket via S3 API (rclone).

    Key: <R2_PREFIX>/<UTC date>/<filename>; public URL via bak.moonchan.xyz.
    Used by the vps daily log upload (reboot.sh) since 2026-11-19.
    """
    date = time.strftime("%Y-%m-%d", time.gmtime())
    prefix = (R2_PREFIX or "").strip("/")
    key = "/".join(p for p in (prefix, date, filename) if p)
    fd, tmp = tempfile.mkstemp(prefix="r2upload-")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        print(f"Uploading {filename} ({len(data)} bytes) -> {R2_REMOTE}/{key} ...")
        subprocess.run([RCLONE_BIN, "copyto", tmp, f"{R2_REMOTE}/{key}"],
                       check=True, timeout=600)
    finally:
        os.remove(tmp)
    public_url = f"{R2_PUBLIC_BASE}/{urllib.parse.quote(key)}"
    with open(".last_upload_url", "w") as f:
        f.write(public_url)
    print(f"Uploaded(R2): {public_url}")
    return public_url


def upload_bytes(data, filename, content_type=None):
    """Upload raw bytes, return public URL."""
    if R2_PREFIX is not None:
        return upload_bytes_r2(data, filename)
    if content_type is None:
        if filename.endswith('.gz') or filename.endswith('.tar.gz'):
            content_type = 'application/gzip'
        else:
            mime_type, _ = mimetypes.guess_type(filename)
            content_type = mime_type or 'application/octet-stream'

    headers = {
        'Content-Type': content_type,
        'X-File-Name': urllib.parse.quote(filename)
    }
    print(f"Uploading {filename} ({len(data)} bytes, {content_type})...")
    r = requests.put(UPLOAD_URL, headers=headers, data=data, timeout=120)
    r.raise_for_status()
    result = r.json()
    if 'error' in result:
        raise Exception(f"Upload failed: {result['error']}")

    public_url = result.get('url') or result.get('data', {}).get('url')
    if not public_url:
        raise Exception(f"No url in response: {result}")

    with open(".last_upload_url", "w") as f:
        f.write(public_url)

    print(f"Uploaded: {public_url}")
    return public_url


def gzip_file(filepath):
    """Gzip a single file, return (temp_path, gz_name)."""
    base = os.path.basename(filepath)
    gz_name = base + ".gz" if not base.endswith(".gz") else base
    tmp = os.path.join(tempfile.gettempdir(), gz_name)
    with open(filepath, 'rb') as f_in:
        with gzip.open(tmp, 'wb') as f_out:
            f_out.write(f_in.read())
    print(f"Gzipped: {len(open(tmp, 'rb').read())} bytes")
    return tmp, gz_name


def tar_gz_dir(dirpath):
    """Tar+gzip a directory, return (temp_path, tar_gz_name)."""
    base = os.path.basename(os.path.normpath(dirpath))
    tar_name = base + ".tar.gz"
    tmp = os.path.join(tempfile.gettempdir(), tar_name)
    subprocess.run(["tar", "-czf", tmp, "-C", os.path.dirname(os.path.abspath(dirpath)), base],
                   check=True)
    print(f"Archived: {tar_name}")
    return tmp, tar_name


def build_viewer_url(public_url, original_name, is_gzipped):
    """Build a viewer URL for uploaded content.

    - .md.gz → gzip viewer + &markdown=true
    - .md (not gzipped) → page.moonchan.xyz markdown parser
    - Other gzipped text → gzip_viewer.html
    """
    ext = os.path.splitext(original_name)[1].lower()
    if ext == ".md":
        # encoded = urllib.parse.quote(public_url, safe='')
        encoded = public_url
        if is_gzipped:
            return f"{GZIP_VIEWER}?url={encoded}&markdown=true"
        else:
            return f"{MD_PARSER_BASE}{encoded}#markdown-parser"
    elif is_gzipped:
        encoded = urllib.parse.quote(public_url, safe='')
        return f"{GZIP_VIEWER}?url={encoded}"
    return None


def post_to_666(filename, public_url, viewer_url=None):
    """Post upload result to Board 666 (skipped with --no-post)."""
    if SKIP_BOARD_POST:
        print("Board 666 post skipped (--no-post)")
        return None
    session = get_moonchan_session()
    url = f"{MOONCHAN_BASE}?bid={BOARD_666_BID}&tid=0"
    ts = time.strftime("%Y-%m-%d %H:%M:%S")

    lines = []
    if viewer_url:
        lines.append(f"[Preview]({viewer_url})")
    lines.append(f"[Download]({public_url})")
    lines.append(ts)

    payload = {
        "id": "",
        "no": 0,
        "n": "ClaudeBot",
        "t": f"Upload: {filename}",
        "txt": "\n\n".join(lines),
        "p": ""
    }
    r = session.post(url, json=payload, timeout=10)
    r.raise_for_status()
    print(f"Posted to Board 666: HTTP {r.status_code}")
    return r.status_code


def print_result(public_url, viewer_url):
    print()
    print("=" * 50)
    print("Upload Successful!")
    print(f"  Download: {public_url}")
    if viewer_url:
        print(f"  Preview:  {viewer_url}")
    print("=" * 50)


def main():
    global R2_PREFIX, SKIP_BOARD_POST
    args = sys.argv[1:]
    use_gzip = False
    positional = []

    for a in args:
        if a == "--gzip":
            use_gzip = True
        elif a == "--r2":
            R2_PREFIX = os.environ.get("UPLOAD_R2_PREFIX", "upload")
        elif a.startswith("--r2-prefix="):
            R2_PREFIX = a.split("=", 1)[1].strip("/")
        elif a == "--no-post":
            SKIP_BOARD_POST = True
        else:
            positional.append(a)

    file_path = positional[0] if positional else None

    # --- Directory upload (always tar.gz) ---
    if file_path and os.path.isdir(file_path):
        print(f"Directory: {file_path}")
        archive_path, archive_name = tar_gz_dir(file_path)
        try:
            data = open(archive_path, 'rb').read()
            public_url = upload_bytes(data, archive_name)
            post_to_666(archive_name, public_url)
            print_result(public_url, None)
        finally:
            os.remove(archive_path)
        return

    # --- File upload ---
    if file_path:
        if not os.path.exists(file_path):
            print(f"Error: {file_path} not found.")
            sys.exit(1)

        original_name = os.path.basename(file_path)

        if use_gzip:
            if not is_text_file(file_path):
                print("Error: --gzip only supported for text files.")
                sys.exit(1)
            gz_path, gz_name = gzip_file(file_path)
            try:
                data = open(gz_path, 'rb').read()
                public_url = upload_bytes(data, gz_name)
                viewer_url = build_viewer_url(public_url, original_name, is_gzipped=True)
                post_to_666(gz_name, public_url, viewer_url)
                print_result(public_url, viewer_url)
            finally:
                os.remove(gz_path)
            return

        # Direct upload (no gzip)
        data = open(file_path, 'rb').read()
        public_url = upload_bytes(data, original_name)
        ext = os.path.splitext(original_name)[1].lower()
        if ext == ".md":
            viewer_url = build_viewer_url(public_url, original_name, is_gzipped=False)
        elif ext == ".gz":
            viewer_url = build_viewer_url(public_url, original_name, is_gzipped=True)
        else:
            viewer_url = None
        post_to_666(original_name, public_url, viewer_url)
        print_result(public_url, viewer_url)
        return

    # --- Stdin ---
    if not sys.stdin.isatty():
        content = sys.stdin.read()
        data = content.encode('utf-8')
        if use_gzip:
            gz_name = f"upload_{int(time.time())}.txt.gz"
            tmp = os.path.join(tempfile.gettempdir(), gz_name)
            with gzip.open(tmp, 'wb') as f:
                f.write(data)
            try:
                gz_data = open(tmp, 'rb').read()
                public_url = upload_bytes(gz_data, gz_name)
                viewer_url = build_viewer_url(public_url, "upload.txt", is_gzipped=True)
                post_to_666(gz_name, public_url, viewer_url)
                print_result(public_url, viewer_url)
            finally:
                os.remove(tmp)
        else:
            filename = f"upload_{int(time.time())}.txt"
            public_url = upload_bytes(data, filename)
            post_to_666(filename, public_url)
            print_result(public_url, None)
        return

    # No input
    print("Usage:")
    print("  upload.py <file>               Upload file directly")
    print("  upload.py <file> --gzip        Gzip text file then upload")
    print("  upload.py <folder>             Tar.gz folder then upload")
    print("  cat data | upload.py [--gzip]  Upload from stdin")
    print("  ... --r2 [--r2-prefix=DIR]    上传到 CF R2 桶 bak（S3 API via rclone）")
    print("  ... --no-post                 不投递 Board 666（测试/纯备份）")
    sys.exit(1)


if __name__ == "__main__":
    main()
