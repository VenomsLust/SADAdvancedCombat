"""The Advanced Combat core: mod files, feature registry and the loop."""

import re

from conftest import MOD, code_files


def test_core_loads_first_and_items_match_metadata():
    files = code_files()
    assert files[0] == "Code/AdvancedCombat.lua"
    items = re.findall(r"'CodeFileName', \"([^\"]+)\"", (MOD / "items.lua").read_text(encoding="utf-8"))
    assert items == files
    assert all((MOD / f).is_file() for f in files)
    meta = (MOD / "metadata.lua").read_text(encoding="utf-8")
    assert "'id', \"AdvancedCombat\"" in meta


def test_features_register_in_load_order(mod):
    rt, AC = mod()
    names = [AC.features[i].name for i in range(1, len(AC.features) + 1)]
    assert names[0] == "Skirmish"
    assert rt.eval("rawequal")(AC.by_name.Skirmish, AC.Skirmish)


def test_loads_without_leaking_globals(mod):
    rt, AC = mod()
    g = rt.globals()
    # Mod globals live in the mod's env, not the game's _G.
    assert g.AdvancedCombat is None and AC is not None


def test_step_installs_when_due_and_ticks_active_features_only(mod):
    rt, AC = mod()
    fake = rt.eval("""function(name, on)
      return {
        install = function() Log[#Log + 1] = name .. ".install" end,
        active = function() return on end,
        tick = function() Log[#Log + 1] = name .. ".tick" end,
      }
    end""")
    AC.features = rt.table_from([])
    AC.register("On", fake("On", True))
    AC.register("Off", fake("Off", False))
    rt.execute("Log = {}")  # register() installs immediately: start counting after it
    AC.last_install = None
    AC.step(10000)
    AC.step(10500)  # install not due again yet
    assert list(rt.globals().Log.values()) == ["On.install", "Off.install", "On.tick", "On.tick"]


def test_a_failing_feature_does_not_stop_the_others(mod):
    rt, AC = mod()
    rt.execute("Ticks = 0")
    AC.features = rt.table_from([])
    AC.register("Broken", rt.eval("{ tick = function() error('boom') end }"))
    AC.register("Fine", rt.eval("{ tick = function() Ticks = Ticks + 1 end }"))
    AC.step(0)
    assert rt.globals().Ticks == 1


def test_describe_lists_features_settings_and_stats(mod):
    rt, AC = mod()
    d = AC.describe()
    assert d.api == 1 and d.version == AC.Version
    sk = d.features.Skirmish
    assert sk.toggle == "sad_skirmish" and sk.config.keep_min == 93
    assert sk.config.notifications is None  # only plain settings
    assert sk.stats.steps_back == 0


def test_set_checks_names_and_types_and_clamps(mod):
    rt, AC = mod()
    assert AC.set("Skirmish", "keep_min", 80) == 80 and AC.Skirmish.Config.keep_min == 80
    assert AC.set("Skirmish", "keep_min", 500) == 100  # clamped to Limits
    assert AC.set("Skirmish", "keep_min", "62.5") == 62.5  # numbers from strings
    value, err = AC.set("Skirmish", "nope", 1)
    assert value is None and "no setting" in err
    value, err = AC.set("Skirmish", "keep_min", True)
    assert value is None and "number" in err
    value, err = AC.set("Nope", "keep_min", 1)
    assert value is None and "no feature" in err


def test_toggle_uses_the_panel_setter(mod):
    rt, AC = mod()
    rt.execute("""Unit = { handle = 7, Calls = 0 }
      function Unit:rfnSetRestriction(id, v) self.Calls = self.Calls + 1; self[id] = v end""")
    u = rt.globals().Unit
    assert AC.toggle("Skirmish", u, True) and u.sad_skirmish is True and u.Calls == 1
    assert AC.is_on("Skirmish", u)
    assert AC.toggle("Skirmish", u, False) and u.sad_skirmish is False
    assert not AC.is_on("Skirmish", u)


def test_mod_definition_files_parse(mod):
    # The game drops a mod whose metadata.lua doesn't load (it vanished from the
    # Mod Manager once over a raw newline inside the description string).
    rt, AC = mod()
    load = rt.eval("""function(src)
      local env = { PlaceObj = function(cls, t) return { cls = cls, props = t } end, set = function() return {} end }
      local f, err = load(src, "def", "t", env)
      if not f then return { err = err } end
      return { ok = f() }
    end""")
    for name in ("metadata.lua", "items.lua"):
        result = load((MOD / name).read_text(encoding="utf-8"))
        assert result.ok is not None, f"{name}: {result.err}"


def test_loop_keeps_up_with_the_game_speed(mod):
    rt, AC = mod()
    for factor, ms in ((0, 250), (1000, 250), (2000, 125), (5000, 50), (10000, 50)):
        rt.execute(f"function GetTimeFactor() return {factor} end")
        assert AC.interval() == ms


def test_only_game_time_features_tick_on_the_extra_passes(mod):
    rt, AC = mod()
    assert AC.Skirmish.game_time is True
    rt.execute("Log = {}")
    AC.features = rt.table_from([])
    AC.register("Quick", rt.eval("{ game_time = true, tick = function() Log[#Log + 1] = 'Quick' end }"))
    AC.register("Normal", rt.eval("{ tick = function() Log[#Log + 1] = 'Normal' end }"))
    rt.execute("Passes = 0; function GetTimeFactor() return 5000 end")
    rt.globals().AC = AC
    rt.execute("""AC.running = nil
      function Sleep(ms) Passes = Passes + 1; if Passes == 10 then AC.running = false end end""")
    AC.Start()  # the stub runs the loop right here: 10 passes of 50 ms
    log = list(rt.globals().Log.values())
    assert log.count("Quick") == 10 and log.count("Normal") == 2
