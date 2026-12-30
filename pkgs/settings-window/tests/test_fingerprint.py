import pytest

pytest.importorskip("gi")
from settings_window import catalog as c


def test_page_shows_only_with_a_reader():
    def ids(caps):
        return [p.id for p in c.visible_pages(caps)]
    assert "fingerprint" in ids({"labwc", "fingerprint"})
    assert "fingerprint" not in ids({"labwc"})


def test_statuses():
    from settings_window import fingerprint as f
    assert f.step("enroll-stage-passed", False)[0] == "passed"
    assert f.step("enroll-completed", True)[0] == "finished"
    assert f.step("verify-match", True)[0] == "finished"
    assert f.step("enroll-too-fast", False) == ("retry", f.RETRY["too-fast"])
    assert f.step("verify-retry-scan", False) == ("retry", f.RETRY["retry-scan"])
    assert f.step("verify-no-match", True) == ("failed", f.FAILED["verify-no-match"])
    assert f.step("enroll-unknown-error", True) == ("failed", f.NO_READER)


def test_words():
    from settings_window import fingerprint as f
    assert f.FINGERS["right-index-finger"] == "Right index finger" and len(f.FINGERS) == 10
    assert f.saved_text(["left-thumb"]) == "Set up now: left thumb."
    assert "password" in f.explain("net.reactivated.Fprint.Error.PermissionDenied")
    assert f.explain(None) == f.NO_READER
