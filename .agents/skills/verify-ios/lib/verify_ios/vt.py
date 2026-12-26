"""The shared trace writer, .agents/apple-verify-trace/vtrace.py, loaded by path (its folder isn't a package).

Each device run of `prove` writes `<attempt>/<device>/trace.jsonl` through it (harness._run_device); outside a run
every call is a no-op.
"""
import importlib.util, os, sys

from .env import SKILL

PATH = os.path.join(os.path.dirname(os.path.dirname(SKILL)), "apple-verify-trace", "vtrace.py")

if "vtrace" in sys.modules:
    vtrace = sys.modules["vtrace"]
else:
    _spec = importlib.util.spec_from_file_location("vtrace", PATH)
    vtrace = importlib.util.module_from_spec(_spec)
    sys.modules["vtrace"] = vtrace
    _spec.loader.exec_module(vtrace)


ABSENT = {"NOT_FOUND", "TIMEOUT"}   # runner codes for an element that never showed (harness.ABSENT)


def note_gap(e):
    """Count a failure that says the proof couldn't find or couldn't do something, once per exception: Unsupported,
    or an element that never showed (runner code NOT_FOUND or TIMEOUT). AMBIGUOUS is counted by the driver."""
    from .env import Unsupported
    if getattr(e, "_vtrace_gap", False) or vtrace.current() is None:
        return
    code = ((getattr(e, "extra", None) or {}).get("runner") or {}).get("code")
    if isinstance(e, Unsupported):
        vtrace.count("unsupported")
    elif code in ABSENT:
        vtrace.count("element_not_found", code=code)
    else:
        return
    try:
        e._vtrace_gap = True
    except AttributeError:
        pass
