import subprocess

from uniremote.pinnacle_window import place_own_window


def fake_run(stdout, calls):
    def run(cmd, **kw):
        calls.append(cmd)
        return subprocess.CompletedProcess(cmd, 0, stdout=stdout, stderr="")
    return run


def test_centres_without_touching_the_width():
    calls = []
    assert place_own_window(run=fake_run("uniremote-ok\n", calls)) is True
    assert calls[0][:3] == ["pinnacle", "client", "-e"]
    assert "local width = nil or size.width" in calls[0][3]
    assert "width = nil }" in calls[0][3]


def test_width_is_sent_as_a_plain_integer():
    calls = []
    place_own_window(659.6, run=fake_run("uniremote-ok\n", calls))
    assert "width = 659 }" in calls[0][3]


def test_no_window_is_not_success():
    # pinnacle client exits 0 on a Lua error or an early return alike
    assert place_own_window(run=fake_run("", [])) is False


def test_pinnacle_missing_is_not_an_error():
    def run(cmd, **kw):
        raise FileNotFoundError("pinnacle")
    assert place_own_window(run=run) is False
