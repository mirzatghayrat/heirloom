import sys
from pathlib import Path

# The service runs its modules as top-level files (runtime/service/*.py); tests import them the same way.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "service"))
