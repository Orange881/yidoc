"""Request deadlines for the macOS document workers."""
import signal
from contextlib import contextmanager

REQUEST_TIMEOUT_SECONDS = 600


@contextmanager
def model_deadline():
    # Both desktop and web dispatch model calls in a dedicated worker's main thread.
    def expired(_number, _frame):
        raise TimeoutError("模型请求达到时间上限")
    previous = signal.signal(signal.SIGALRM, expired)
    try:
        signal.setitimer(signal.ITIMER_REAL, REQUEST_TIMEOUT_SECONDS)
        yield
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous)
