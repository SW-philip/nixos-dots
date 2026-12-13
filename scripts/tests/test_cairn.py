#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_cairn.py"""
import sys
import tempfile  # noqa: F401  (Task 11 uses it)
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "home/pinnacle/cairn"))
import cairn_core as core


def note(c, summary="s", app="App", urgency=1, expire=-1, replaces=0, actions=(), hints=None, now=1000):
    h = {"urgency": urgency, **(hints or {})}
    return c.notify(app, replaces, "", summary, "body", list(actions), h, expire, now)


def timers(effects):
    return {e[1]: e[2] for e in effects if e[0] == "timer"}


class Notify(unittest.TestCase):
    def test_ids_increase_and_frame_carries_fields(self):
        c = core.Core()
        a, _ = note(c, "one")
        b, _ = note(c, "two", hints={"desktop-entry": "signal"}, actions=["default", "", "reply", "Reply"])
        self.assertEqual((a, b), (1, 2))
        f = c.frame(quiet=False)
        self.assertEqual([i["summary"] for i in f["items"]], ["two", "one"])  # newest first
        top = f["items"][0]
        self.assertEqual(top["entry"], "signal")
        self.assertEqual(top["actions"], [["default", ""], ["reply", "Reply"]])
        self.assertEqual((top["read"], top["toast"]), (False, True))
        self.assertEqual(f["unread"], 2)
        self.assertNotIn("resident", top)

    def test_replace_keeps_id_and_restarts_timer(self):
        c = core.Core()
        a, _ = note(c, "one")
        b, eff = note(c, "uno", replaces=a, now=1005)
        self.assertEqual(a, b)
        self.assertEqual([i["summary"] for i in c.frame(False)["items"]], ["uno"])
        self.assertEqual(timers(eff)[a], 6.0)

    def test_replace_of_unknown_id_is_a_new_item(self):
        c = core.Core()
        a, _ = note(c, replaces=77)
        self.assertEqual(a, 1)

    def test_default_timeouts_by_urgency(self):
        c = core.Core()
        lo, e1 = note(c, urgency=0)
        no, e2 = note(c, urgency=1)
        cr, e3 = note(c, urgency=2)
        self.assertEqual(timers(e1)[lo], 4.0)
        self.assertEqual(timers(e2)[no], 6.0)
        self.assertIsNone(timers(e3)[cr])

    def test_explicit_expire_timeout_wins(self):
        c = core.Core()
        a, eff = note(c, expire=2500)
        self.assertEqual(timers(eff)[a], 2.5)

    def test_bad_urgency_is_normal(self):
        c = core.Core()
        note(c, urgency=9)
        self.assertEqual(c.frame(False)["items"][0]["urgency"], 1)

    def test_bool_urgency_is_normal(self):
        c = core.Core()
        note(c, urgency=True)
        u = c.frame(False)["items"][0]["urgency"]
        self.assertEqual((type(u), u), (int, 1))

    def test_zero_timeout_is_sticky(self):
        c = core.Core()
        a, eff = note(c, expire=0)
        self.assertIsNone(timers(eff)[a])
        self.assertTrue(c.frame(False)["items"][0]["toast"])
        self.assertEqual(c.expire(a), [])
        self.assertEqual(len(c.items), 1)

    def test_frame_order_is_recency_not_time(self):
        c = core.Core()
        a, _ = note(c, "one", now=1000)
        b, _ = note(c, "two", now=1000)
        note(c, "uno", replaces=a, now=1000)
        f = c.frame(False)
        self.assertEqual([i["id"] for i in f["items"]], [a, b])
        self.assertEqual([i["id"] for i in f["items"] if i["toast"]], [a, b])


class Lifecycle(unittest.TestCase):
    def test_default_expiry_hides_but_keeps(self):
        c = core.Core()
        a, _ = note(c)
        self.assertEqual(c.expire(a), [])
        item = c.frame(False)["items"][0]
        self.assertEqual((item["id"], item["toast"]), (a, False))

    def test_explicit_expiry_closes_reason_1(self):
        c = core.Core()
        a, _ = note(c, expire=1000)
        self.assertEqual(c.expire(a), [("closed", a, core.EXPIRED)])
        self.assertEqual(c.frame(False)["items"], [])

    def test_explicit_timeout_is_lifetime_under_dnd(self):
        c = core.Core()
        c.set_dnd(True)
        a, eff = note(c, expire=3000)
        self.assertEqual(timers(eff)[a], 3.0)
        self.assertFalse(c.frame(False)["items"][0]["toast"])
        self.assertEqual(c.expire(a), [("closed", a, core.EXPIRED)])

    def test_stack_overflow_keeps_lifetime_timer(self):
        c = core.Core()
        a, _ = note(c, expire=3000)
        note(c)
        note(c)
        _, eff = note(c)
        self.assertFalse(next(i for i in c.frame(False)["items"] if i["id"] == a)["toast"])
        self.assertNotIn(a, timers(eff))

    def test_center_and_dnd_keep_lifetime_timer(self):
        c = core.Core()
        a, _ = note(c, expire=3000)
        b, _ = note(c)
        eff = c.set_center(True)
        self.assertNotIn(a, timers(eff))
        self.assertIsNone(timers(eff)[b])
        c.set_center(False)
        d, _ = note(c, expire=3000)
        self.assertNotIn(d, timers(c.set_dnd(True)))

    def test_dismiss_close_and_unknown(self):
        c = core.Core()
        a, _ = note(c)
        b, _ = note(c)
        self.assertIn(("closed", a, core.DISMISSED), c.dismiss(a))
        self.assertIn(("closed", b, core.CLOSED), c.close(b))
        self.assertEqual(c.dismiss(99), [])
        self.assertEqual(c.close(99), [])
        self.assertEqual(c.expire(99), [])

    def test_action_invokes_then_closes(self):
        c = core.Core()
        a, _ = note(c, actions=["default", "", "yes", "Yes"])
        eff = c.action(a, "yes")
        self.assertEqual(eff[0], ("invoked", a, "yes"))
        self.assertIn(("closed", a, core.DISMISSED), eff)
        self.assertEqual(c.frame(False)["items"], [])

    def test_action_on_resident_keeps_item(self):
        c = core.Core()
        a, _ = note(c, actions=["yes", "Yes"], hints={"resident": True})
        eff = c.action(a, "yes")
        self.assertEqual(eff[0], ("invoked", a, "yes"))
        self.assertNotIn("closed", [e[0] for e in eff])
        self.assertFalse(c.frame(False)["items"][0]["toast"])

    def test_unknown_action_key_is_ignored(self):
        c = core.Core()
        a, _ = note(c, actions=["yes", "Yes"])
        self.assertEqual(c.action(a, "no"), [])

    def test_clear_all_or_one_app(self):
        c = core.Core()
        note(c, app="A")
        note(c, app="B")
        note(c, app="A")
        c.clear("A")
        self.assertEqual([i["app"] for i in c.frame(False)["items"]], ["B"])
        c.clear(None)
        self.assertEqual(c.frame(False)["items"], [])


class Modes(unittest.TestCase):
    def test_dnd_keeps_only_critical_toasts(self):
        c = core.Core()
        note(c)
        c.set_dnd(True)
        self.assertFalse(c.frame(False)["items"][0]["toast"])  # hidden on DND on
        b, eff = note(c)
        cr, _ = note(c, urgency=2)
        toast = {i["id"]: i["toast"] for i in c.frame(False)["items"]}
        self.assertEqual((toast[b], toast[cr]), (False, True))
        self.assertIsNone(timers(eff)[b])
        self.assertTrue(c.frame(False)["dnd"])

    def test_dnd_keeps_existing_critical_toast(self):
        c = core.Core()
        cr, _ = note(c, urgency=2)
        eff = c.set_dnd(True)
        self.assertNotIn(cr, timers(eff))
        self.assertTrue(c.frame(False)["items"][0]["toast"])

    def test_center_marks_read_and_suppresses_toasts(self):
        c = core.Core()
        note(c)
        c.set_center(True)
        f = c.frame(False)
        self.assertEqual((f["unread"], f["items"][0]["toast"], f["center"]), (0, False, True))
        note(c)
        new = c.frame(False)["items"][0]
        self.assertEqual((new["read"], new["toast"]), (True, False))
        c.set_center(False)
        note(c, now=2000)
        self.assertEqual(c.frame(False)["unread"], 1)
        c.read_all()
        self.assertEqual(c.frame(False)["unread"], 0)

    def test_stack_holds_three(self):
        c = core.Core()
        ids = [note(c)[0] for _ in range(3)]
        d, eff = note(c)
        self.assertIsNone(timers(eff)[ids[0]])
        shown = [i["id"] for i in c.frame(False)["items"] if i["toast"]]
        self.assertEqual(shown, [d, ids[2], ids[1]])
        self.assertIn(ids[0], [i["id"] for i in c.frame(False)["items"]])

    def test_cap_drops_oldest_read_first(self):
        c = core.Core()
        note(c, now=1)
        second, _ = note(c, now=2)
        c.set_center(True)  # everything so far read
        c.set_center(False)
        for n in range(core.CAP - 2):
            note(c, now=10 + n)
        c.items[0]["read"] = False  # first unread again: second is the oldest read
        _, eff = note(c, now=500)
        self.assertIn(("closed", second, core.EXPIRED), eff)
        self.assertEqual(len(c.items), core.CAP)

    def test_sound_rules(self):
        c = core.Core()
        n, _ = note(c, app="Signal")
        cr, _ = note(c, app="Signal", urgency=2)
        bat, _ = note(c, app="battery")
        self.assertEqual(c.sound_for(n, quiet=False, muted=set()), "notify")
        self.assertEqual(c.sound_for(cr, quiet=False, muted=set()), "alert")
        self.assertIsNone(c.sound_for(n, quiet=True, muted=set()))
        self.assertIsNone(c.sound_for(n, quiet=False, muted={"Signal"}))
        self.assertEqual(c.sound_for(cr, quiet=False, muted={"Signal"}), "alert")
        self.assertIsNone(c.sound_for(bat, quiet=False, muted=set()))
        self.assertIsNone(c.sound_for(999, quiet=False, muted=set()))
        for app in ("usb", "monitor", "Tether"):
            s, _ = note(c, app=app)
            self.assertIsNone(c.sound_for(s, quiet=False, muted=set()))
        anchored, _ = note(c, app="batteryd")
        self.assertEqual(c.sound_for(anchored, quiet=False, muted=set()), "notify")
        c.set_center(True)
        self.assertIsNone(c.sound_for(cr, quiet=False, muted=set()))
        c.set_center(False)
        c.set_dnd(True)
        self.assertIsNone(c.sound_for(cr, quiet=False, muted=set()))

    def test_flag(self):
        self.assertTrue(core.flag(False, "toggle"))
        self.assertFalse(core.flag(True, "off"))
        with self.assertRaises(KeyError):
            core.flag(True, "maybe")


if __name__ == "__main__":
    unittest.main()
