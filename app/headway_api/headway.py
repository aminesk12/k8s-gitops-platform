"""Service regularity from passage times. Pure functions, no web code."""
from dataclasses import dataclass
from datetime import datetime
from statistics import mean, median, quantiles

IRREGULAR_RATIO = 1.5  # a gap this many times longer than the usual one


@dataclass(frozen=True)
class Regularity:
    trains: int
    average_seconds: int
    median_seconds: int
    p90_seconds: int
    longest_seconds: int
    irregular_gaps: int
    irregular_percent: float


def gaps_seconds(passages: list[datetime]) -> list[float]:
    """Time between consecutive trains. Input order and duplicates don't matter."""
    times = sorted(set(passages))
    return [(b - a).total_seconds() for a, b in zip(times, times[1:], strict=False)]


def regularity(passages: list[datetime]) -> Regularity:
    gaps = gaps_seconds(passages)
    if not gaps:
        raise ValueError("at least two different passage times are needed")
    usual = median(gaps)
    irregular = sum(gap > IRREGULAR_RATIO * usual for gap in gaps)
    p90 = quantiles(gaps, n=10, method="inclusive")[-1] if len(gaps) > 1 else gaps[0]
    return Regularity(
        trains=len(gaps) + 1,
        average_seconds=round(mean(gaps)),
        median_seconds=round(usual),
        p90_seconds=round(p90),
        longest_seconds=round(max(gaps)),
        irregular_gaps=irregular,
        irregular_percent=round(100 * irregular / len(gaps), 1),
    )
