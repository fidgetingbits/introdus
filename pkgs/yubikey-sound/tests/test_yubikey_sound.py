import datetime as dt
import itertools
import json
import random

import pytest
import yubikey_sound as ys

DAY1 = dt.datetime(2026, 12, 14, 9, 0, tzinfo=dt.UTC)


def always(_path):
    return True


def sound(file="/s/a.ogg", **kw):
    return {"file": file, **kw}


def manifest(**kw):
    base = {
        "version": 1,
        "order": ["a", "b", "c"],
        "sounds": {
            "a": sound("/s/a.ogg"),
            "b": sound("/s/b.ogg"),
            "c": sound("/s/c.ogg"),
        },
    }
    base.update(kw)
    return base


# -- merge ----------------------------------------------------------------


def test_rotation_specificity_beats_layer():
    m = manifest(rotation={"mode": "count", "count": 5})
    m["sounds"]["b"]["rotation"] = {"mode": "daily"}
    o = {
        "rotation": {"mode": "never"},
        "sounds": {"c": {"rotation": {"mode": "every"}}},
    }
    cfg = ys.merge(m, o)
    # override global beats manifest global
    assert cfg.sounds["a"].rotation == {"mode": "never"}
    # manifest per-sound beats override global
    assert cfg.sounds["b"].rotation == {"mode": "daily", "days": 1}
    # override per-sound beats everything
    assert cfg.sounds["c"].rotation == {"mode": "every"}


def test_default_rotation_and_description():
    cfg = ys.merge(manifest(), {})
    assert cfg.sounds["a"].rotation == {"mode": "every"}
    assert cfg.sounds["a"].description == "a"
    assert cfg.sounds["a"].gain == 100
    assert cfg.selection == "sequential"
    assert cfg.stop_on_touch is True


def test_override_can_reenable_nix_disabled_sound():
    m = manifest()
    m["sounds"]["b"]["enabled"] = False
    assert not ys.merge(m, {}).sounds["b"].enabled
    cfg = ys.merge(m, {"sounds": {"b": {"enabled": True}}})
    assert cfg.sounds["b"].enabled
    assert cfg.sounds["b"].overridden == ["enabled"]


def test_user_added_and_orphaned_sounds():
    o = {
        "sounds": {
            "mine": {"file": "/home/u/x.ogg", "description": "Mine"},
            "gone": {"enabled": False},
        }
    }
    cfg = ys.merge(manifest(), o)
    assert cfg.sounds["mine"].source == "user"
    assert cfg.sounds["mine"].description == "Mine"
    assert cfg.orphaned == ["gone"]
    assert cfg.order == ["a", "b", "c", "mine"]


def test_invalid_override_falls_back_with_warning():
    m = manifest(rotation={"mode": "count", "count": 2})
    cfg = ys.merge(m, {"rotation": {"mode": "count", "count": 0}, "selection": "nope"})
    assert cfg.sounds["a"].rotation == {"mode": "count", "count": 2}
    assert cfg.selection == "sequential"
    assert len(cfg.warnings) == 2


def test_override_order_appends_missing_ids():
    o = {"order": ["c", "zzz"], "sounds": {"u": {"file": "/u.ogg"}}}
    cfg = ys.merge(manifest(), o)
    assert cfg.order == ["c", "a", "b", "u"]


def test_nix_ids_not_in_manifest_order_are_appended():
    m = manifest(order=["b"])
    assert ys.merge(m, {}).order == ["b", "a", "c"]


def test_pin_to_unknown_sound_is_ignored():
    cfg = ys.merge(manifest(), {"pin": "nope"})
    assert cfg.pin is None
    assert any("pinned" in w for w in cfg.warnings)


# -- rotation -------------------------------------------------------------


def play(cfg, state, now=DAY1, exists=always, **kw):
    sid = ys.select(cfg, state, now, exists=exists, **kw)
    if sid:
        ys.record_play(state, sid, now)
    return sid


def test_every_rotates_sequentially_and_wraps():
    cfg = ys.merge(manifest(), {})
    state = {}
    assert [play(cfg, state) for _ in range(4)] == ["a", "b", "c", "a"]


def test_count_rotation():
    cfg = ys.merge(manifest(rotation={"mode": "count", "count": 2}), {})
    state = {}
    assert [play(cfg, state) for _ in range(5)] == ["a", "a", "b", "b", "c"]


def test_never_rotation_stays():
    cfg = ys.merge(manifest(rotation={"mode": "never"}), {})
    state = {}
    assert [play(cfg, state) for _ in range(3)] == ["a", "a", "a"]


def test_daily_rotation_uses_calendar_day():
    cfg = ys.merge(manifest(rotation={"mode": "daily"}), {})
    state = {}
    late = DAY1.replace(hour=23, minute=59)
    after_midnight = DAY1 + dt.timedelta(hours=15, minutes=1)  # 00:01 next day
    assert play(cfg, state, DAY1) == "a"
    assert play(cfg, state, late) == "a"
    assert play(cfg, state, after_midnight) == "b"
    assert state["since_date"] == "2026-12-15"


def test_daily_rotation_every_n_days():
    cfg = ys.merge(manifest(rotation={"mode": "daily", "days": 2}), {})
    state = {}
    assert play(cfg, state, DAY1) == "a"
    assert play(cfg, state, DAY1 + dt.timedelta(days=1)) == "a"
    assert play(cfg, state, DAY1 + dt.timedelta(days=2)) == "b"


def test_disabled_and_missing_sounds_are_skipped():
    cfg = ys.merge(manifest(), {"sounds": {"b": {"enabled": False}}})
    state = {}

    def exists(path):
        return path != "/s/c.ogg"

    assert [play(cfg, state, exists=exists) for _ in range(3)] == ["a", "a", "a"]


def test_current_disabled_mid_rotation_advances():
    state = {}
    cfg = ys.merge(manifest(rotation={"mode": "never"}), {})
    assert play(cfg, state) == "a"
    cfg = ys.merge(
        manifest(rotation={"mode": "never"}), {"sounds": {"a": {"enabled": False}}}
    )
    assert play(cfg, state) == "b"


def test_no_playable_sounds_returns_none():
    cfg = ys.merge(manifest(), {"sounds": {k: {"enabled": False} for k in "abc"}})
    assert play(cfg, {}) is None


def test_pin_wins_and_does_not_touch_rotation():
    cfg = ys.merge(manifest(), {"pin": "c"})
    state = {}
    assert [play(cfg, state) for _ in range(3)] == ["c", "c", "c"]
    assert "current" not in state


def test_force_next_and_prev():
    cfg = ys.merge(manifest(rotation={"mode": "never"}), {})
    state = {}
    play(cfg, state)
    assert ys.select(cfg, state, DAY1, exists=always, force_next=1) == "b"
    assert ys.select(cfg, state, DAY1, exists=always, force_next=-1) == "a"
    assert ys.select(cfg, state, DAY1, exists=always, force_next=-1) == "c"
    assert state["plays"] == 0


def test_shuffle_never_repeats_and_covers_all():
    m = manifest(selection="shuffle")
    cfg = ys.merge(m, {})
    state = {}
    rng = random.Random(1)
    picks = [play(cfg, state, rng=rng) for _ in range(30)]
    assert all(x != y for x, y in itertools.pairwise(picks))
    assert set(picks) == {"a", "b", "c"}


def test_next_change():
    cfg = ys.merge(manifest(rotation={"mode": "count", "count": 3}), {})
    state = {}
    play(cfg, state)
    assert ys.next_change(cfg, state) == {"after_plays": 2}
    cfg = ys.merge(manifest(rotation={"mode": "daily"}), {})
    state = {}
    play(cfg, state)
    assert ys.next_change(cfg, state) == {"on_date": "2026-12-15"}


# -- CLI / app ------------------------------------------------------------


@pytest.fixture
def env(tmp_path, monkeypatch):
    sounds = tmp_path / "sounds"
    sounds.mkdir()
    for n in "ab":
        (sounds / f"{n}.ogg").write_bytes(b"")
    m = {
        "version": 1,
        "order": ["a", "b"],
        "player": ["true", "{volume}", "{file}"],
        "sounds": {
            "a": {"file": str(sounds / "a.ogg"), "description": "Sound A"},
            "b": {"file": str(sounds / "b.ogg"), "description": "Sound B", "gain": 50},
        },
    }
    (tmp_path / "manifest.json").write_text(json.dumps(m))
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path / "run"))
    monkeypatch.setenv("YUBIKEY_SOUND_MANIFEST", str(tmp_path / "manifest.json"))
    return tmp_path


def status(capsys):
    capsys.readouterr()
    assert ys.main(["status", "--json"]) == 0
    return json.loads(capsys.readouterr().out)


def overrides(env):
    return json.loads((env / "state/yubikey-sound/overrides.json").read_text())


def test_status_defaults(env, capsys):
    st = status(capsys)
    assert [s["id"] for s in st["sounds"]] == ["a", "b"]
    assert st["volume"] == 100 and not st["muted"]
    assert st["sounds"][0]["description"] == "Sound A"
    assert st["warnings"] == []


def test_enable_disable_and_unset_cleans_up(env, capsys):
    assert ys.main(["disable", "a"]) == 0
    assert overrides(env)["sounds"] == {"a": {"enabled": False}}
    assert not status(capsys)["sounds"][0]["enabled"]
    assert ys.main(["unset", "sounds.a.enabled"]) == 0
    assert "sounds" not in overrides(env)
    assert ys.main(["disable", "nope"]) == 2


def test_add_and_remove_user_sound(env, capsys):
    extra = env / "extra.ogg"
    extra.write_bytes(b"")
    assert ys.main(["add", "mine", str(extra), "--description", "Mine"]) == 0
    assert ys.main(["pin", "mine"]) == 0
    st = status(capsys)
    assert st["order"] == ["a", "b", "mine"]
    assert st["sounds"][2]["source"] == "user"
    assert st["pin"] == "mine"
    assert ys.main(["remove", "a"]) == 2  # Nix sounds can't be removed
    assert ys.main(["remove", "mine"]) == 0
    assert overrides(env) == {"version": 1}
    assert ys.main(["add", "x", str(env / "missing.ogg")]) == 2


def test_set_validates(env, capsys):
    assert ys.main(["set", "sounds.a.rotation", '{"mode":"count","count":3}']) == 0
    assert status(capsys)["sounds"][0]["rotation"] == {"mode": "count", "count": 3}
    assert ys.main(["set", "selection", "random"]) == 2
    assert ys.main(["set", "bogus", "1"]) == 2


def test_volume_and_mute_use_legacy_files(env, capsys):
    state = env / "state/yubikey-sound"
    assert ys.main(["volume", "40"]) == 0
    assert (state / "volume").read_text().strip() == "40"
    assert ys.main(["toggle-mute"]) == 0
    assert (state / "muted").exists()
    assert status(capsys)["muted"]
    assert ys.main(["volume", "60"]) == 0  # changing volume unmutes, like the widget
    assert not (state / "muted").exists()


def test_player_args_apply_gain(env):
    app = ys.App(ys.Paths.from_env())
    ys.write_volume(app.paths, 80)
    cfg, _, _ = app.load()
    assert app.player_args(cfg, cfg.sounds["b"]) == ["true", "40", cfg.sounds["b"].file]


def test_gain_cli_boosts_and_resets(env, capsys):
    app = ys.App(ys.Paths.from_env())
    ys.write_volume(app.paths, 80)
    assert ys.main(["gain", "b", "150"]) == 0
    st = status(capsys)
    b = next(s for s in st["sounds"] if s["id"] == "b")
    assert b["gain"] == 150 and b["overridden"] == ["gain"]
    cfg, _, _ = app.load()
    assert app.player_args(cfg, cfg.sounds["b"])[1] == "120"
    assert ys.main(["gain", "b", "reset"]) == 0
    b = next(s for s in status(capsys)["sounds"] if s["id"] == "b")
    assert b["gain"] == 50 and b["overridden"] == []


def test_gain_cli_rejects_out_of_range(env, capsys):
    assert ys.main(["gain", "a", str(ys.MAX_GAIN + 1)]) == 2
    assert ys.main(["gain", "a", "loud"]) == 2
    assert ys.main(["gain", "nope", "50"]) == 2


def test_next_cli_switches_without_counting(env, capsys):
    assert ys.main(["next"]) == 0
    assert capsys.readouterr().out.strip() == "a"
    assert ys.main(["next"]) == 0
    st = status(capsys)
    assert st["current"] == "b" and st["plays"] == 0


# -- daemon ---------------------------------------------------------------


def test_daemon_debounces_and_stops_on_touch(env, capsys):
    app = ys.App(ys.Paths.from_env())
    app.set_key("player", ["sleep", "10"])
    d = ys.Daemon(app)
    d.handle("GPG_1")
    assert d.playing()
    first = d.player
    d.handle("GPG_1")  # same request, no second play
    assert d.player is first
    d.handle("GPG_0")
    assert not d.playing()
    st = status(capsys)
    assert st["current"] == "a" and st["plays"] == 1


def test_daemon_respects_mute(env):
    app = ys.App(ys.Paths.from_env())
    ys.set_muted(app.paths, True)
    d = ys.Daemon(app)
    d.handle("U2F_1")
    assert d.player is None


def test_daemon_rotates_across_touches(env, capsys):
    app = ys.App(ys.Paths.from_env())
    d = ys.Daemon(app)
    for _ in range(3):
        d.handle("MAC_1")
        d.player.wait()
        d.handle("MAC_0")
    st = status(capsys)
    assert st["current"] == "a"  # a, b, a
    assert st["plays"] == 1


def test_manifest_flag_before_or_after_subcommand(env, tmp_path, capsys):
    other = tmp_path / "other.json"
    other.write_text(json.dumps({"sounds": {"z": {"file": "/z.ogg"}}}))
    for argv in (
        ["--manifest", str(other), "list", "--json"],
        ["list", "--json", "--manifest", str(other)],
    ):
        capsys.readouterr()
        assert ys.main(argv) == 0
        assert [s["id"] for s in json.loads(capsys.readouterr().out)] == ["z"]


def test_status_reports_global_rotation(env, capsys):
    assert status(capsys)["rotation"] == {"mode": "every"}
    assert ys.main(["set", "rotation", '{"mode":"daily","days":2}']) == 0
    st = status(capsys)
    assert st["rotation"] == {"mode": "daily", "days": 2}
    assert "rotation" in st["overridden"]


# -- keys -----------------------------------------------------------------


def test_parse_ykman_list_maps_nicknames():
    text = (
        "YubiKey 5C NFC (5.4.3) [OTP+FIDO+CCID] Serial: 17267175\n"
        "Security Key NFC by Yubico (5.4.3) [FIDO]\n"
        "YubiKey 4 (4.3.7) [OTP+FIDO+CCID] Serial: 99\n"
    )
    names = ys.key_names({"keys": {"dark": 17267175, "sk": "[FIDO]"}})
    keys = ys.parse_ykman_list(text, names)
    assert [(k["serial"], k["name"]) for k in keys] == [
        ("17267175", "dark"),
        ("[FIDO]", "sk"),
        ("99", None),
    ]
    assert keys[0]["device"] == "YubiKey 5C NFC (5.4.3) [OTP+FIDO+CCID]"


def test_key_names_ignores_bad_manifest_keys():
    assert ys.key_names({}) == {}
    assert ys.key_names({"keys": ["nope"]}) == {}


# -- export-nix -----------------------------------------------------------


def test_export_nix_renders_module_option_names():
    out = ys.export_nix(
        {
            "version": 1,
            "selection": "shuffle",
            "stop_on_touch": False,
            "pin": "a",
            "sounds": {"magic-word": {"gain": 150, "enabled": False}, "1x": {"description": "${x}"}},
        }
    )
    assert '# pin = "a";' in out
    assert "stopOnTouch = false;" in out
    assert "magic-word = {\n" in out and "enable = false;" in out and "gain = 150;" in out
    assert '"1x" = {' in out and 'description = "\\${x}";' in out
    assert out.count("introdus.services.yubikey-touch-detector.sound = {") == 1


def test_export_nix_cli_without_changes(env, capsys):
    capsys.readouterr()
    assert ys.main(["export-nix"]) == 0
    assert "No runtime changes" in capsys.readouterr().out
    assert ys.main(["gain", "a", "120"]) == 0
    capsys.readouterr()
    assert ys.main(["export-nix"]) == 0
    assert "a = {\n      gain = 120;" in capsys.readouterr().out
