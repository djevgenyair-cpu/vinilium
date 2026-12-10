from typing import Sequence, TypeVar

T = TypeVar("T")


def split_sides(tracks: Sequence[T]) -> tuple[list[T], list[T]]:
    """Split tracks evenly by count into side A and side B.

    With an odd count the extra track goes to side A (9 tracks -> 5 + 4),
    like most real records.
    """
    half = (len(tracks) + 1) // 2
    return list(tracks[:half]), list(tracks[half:])
