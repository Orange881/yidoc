"""Emit structured in-memory desktop events when the desktop worker enables tracing."""
import json
import sys
from threading import Lock
from contextlib import contextmanager
from functools import wraps
from time import monotonic
from uuid import uuid4

enabled = False
_output_lock = Lock()


def write_line(line):
    with _output_lock:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()


class TranslationFormatError(ValueError):
    """Position-only diagnostic safe to show in the call inspector."""


@contextmanager
def span(title, kind="tool", **initial):
    fields = dict(initial)
    if not enabled:
        yield fields
        return
    ident = uuid4().hex
    start = monotonic()

    def emit(state, detail=""):
        event = dict(id=ident, title=title, kind=kind, state=state,
                     seconds=round(monotonic()-start, 3), detail=detail, **fields)
        write_line(json.dumps({"event":event}, ensure_ascii=False))

    emit("running")
    try:
        yield fields
    except Exception as error:
        emit("failed", str(error) if isinstance(error, TranslationFormatError) else type(error).__name__)
        raise
    else:
        emit("done")


def traced(title, kind="tool"):
    def decorate(function):
        @wraps(function)
        def invoke(*args, **kwargs):
            with span(title, kind):
                return function(*args, **kwargs)
        return invoke
    return decorate
