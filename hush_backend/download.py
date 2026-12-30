"""Child process that downloads one model repo into HF_HOME: all of it, or only the files given after it.

Prints JSON lines on stdout: {"total": bytes} first, then {"path": local snapshot} when done.
"""

import json
import os
import sys
import threading
import time

from huggingface_hub import snapshot_download


def _exit_with_parent():
    parent = os.getppid()
    while os.getppid() == parent:
        time.sleep(1)
    os._exit(1)


def main(repo: str, only: list[str]):
    threading.Thread(target=_exit_with_parent, daemon=True).start()
    files = snapshot_download(repo, allow_patterns=only or None, dry_run=True)
    print(json.dumps({"total": sum(f.file_size for f in files)}), flush=True)
    print(json.dumps({"path": snapshot_download(repo, allow_patterns=only or None)}), flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
