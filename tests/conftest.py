"""Loads the Advanced Combat mod into a sandboxed Lua env (see lua_sandbox.py)."""

import re
from pathlib import Path

import pytest

lupa = pytest.importorskip("lupa.lua54")

from lua_sandbox import ENGINE_STUBS, MOD_ENV  # noqa: E402

MOD = Path(__file__).resolve().parents[1] / "mod" / "AdvancedCombat"


def code_files():
    """The code files in metadata.lua order (the game loads them in that order)."""
    meta = (MOD / "metadata.lua").read_text(encoding="utf-8")
    block = re.search(r"'code', \{(.*?)\}", meta, re.S).group(1)
    return re.findall(r'"([^"]+)"', block)


@pytest.fixture
def mod():
    """Returns a function scene -> (runtime, AdvancedCombat table): runs the engine
    stubs and the given scene Lua, then loads every code file of the mod."""

    def load(scene=""):
        rt = lupa.LuaRuntime(unpack_returned_tuples=True)
        rt.execute(ENGINE_STUBS)
        rt.execute(MOD_ENV)
        env = rt.eval("MakeModEnv()")
        run = rt.eval("function(code, env, name) local f = assert(load(code, name, 't', env)); return f() end")
        if scene:
            rt.execute(scene)
        for f in code_files():
            run((MOD / f).read_text(encoding="utf-8"), env, f)
        return rt, env.AdvancedCombat

    return load
