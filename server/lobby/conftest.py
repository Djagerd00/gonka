"""pytest setup: import lobby modules from this folder; never touch a real DB file."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("RB_DB_PATH", ":memory:")
