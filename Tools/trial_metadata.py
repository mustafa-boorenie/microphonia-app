"""Permit only known engine labels and numeric timings in aggregate reports."""
import math

MODELS = {"Apple Intelligence", "OpenWhispr 0.8B"}
_ENGINES = MODELS | {"rules", "Rules (background limit)", "Rules", "Rules (guard)",
                     "Rules (model error)", "Rules (model unavailable)", "Literal", "Snippet", "Verbatim"}


def check_metadata(key):
    engine = key.get("engine")
    elapsed = key.get("milliseconds")
    if (key.get("candidate") not in ("a", "b")
            or not isinstance(engine, str)
            or not set(engine.split(" + ")) <= _ENGINES
            or type(elapsed) not in (int, float)
            or not math.isfinite(elapsed) or elapsed < 0):
        raise ValueError("Invalid engine, side or timing")
