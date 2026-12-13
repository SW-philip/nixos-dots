import sys


def main() -> int:
    from .app import SettingsApp
    return SettingsApp().run(sys.argv)


if __name__ == "__main__":
    sys.exit(main())
