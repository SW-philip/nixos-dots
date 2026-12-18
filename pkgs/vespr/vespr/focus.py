"""Which lines are lit: the one being written, and the stanza around it."""


REACH = 40  # prose can run for thousands of lines without a blank one


def stanza(lines, at):
    """(first, last) line numbers of the run of non-blank lines holding `at`.
    `lines` is a function from line number to text, None past the end."""
    def solid(n):
        text = lines(n) if n >= 0 else None
        return bool(text and text.strip())
    if not solid(at):
        return at, at
    first = last = at
    while at - first < REACH and solid(first - 1):
        first -= 1
    while last - at < REACH and solid(last + 1):
        last += 1
    return first, last
