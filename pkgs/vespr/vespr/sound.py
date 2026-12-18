"""Playback. Through SDL's mixer: spawning pw-play per keystroke lags behind fast typing."""

import os
import random
import sys
from pathlib import Path

VOLUME = {"key": 0.35, "space": 0.35, "return": 0.4, "blocked": 0.5, "half": 0.6, "star": 0.7}


class Sound:
    def __init__(self, directory):
        self.on = True
        self.sounds = {}
        os.environ["PYGAME_HIDE_SUPPORT_PROMPT"] = "1"
        try:
            from pygame import mixer
            mixer.init(44100, -16, 2, 256)
            mixer.set_num_channels(16)
            mixer.set_reserved(1)  # time's channel: typing can't crowd it out
            for p in Path(directory).glob("*.wav"):
                s = mixer.Sound(str(p))
                s.set_volume(VOLUME[p.stem.split("-")[0]])
                self.sounds[p.stem] = s
            self.time = mixer.Channel(0)
        except Exception as e:  # noqa: BLE001 - no audio device must never stop the writing
            self.sounds = {}
            print(f"vespr: no sound: {e}", file=sys.stderr)

    def play(self, name):
        if self.on and name in self.sounds:
            self.sounds[name].play()

    def mark(self, name):
        if self.on and name in self.sounds:
            self.time.play(self.sounds[name])

    def typed(self, text):
        self.play("return" if text.endswith("\n") else "space" if text == " "
                  else f"key-{random.randint(1, 6)}")

    def half(self):
        self.mark("half")

    def star(self, count):
        self.mark(f"star-{(count - 1) % 6 + 1}")
