"""PLAN-ios-mix2 L1: learn where a song's sections start, where its choruses are and where a mix may leave it,
from the Harmonix Set (annotations and published mel spectrograms, no audio), and hold the result against the
rules of TrackAnalyzer on artists that took no part in the training.

usage: train.py <harmonixset checkout> <melspecs folder> [weights.json]
"""
import csv, json, os, re, sys
import numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.preprocessing import StandardScaler

SR, HOP, MELS = 22050, 1024, 80
CONTEXT = 4


def mel_hz(n):
    """Centre frequencies of librosa's default (Slaney) mel bands from 0 to SR/2."""
    def to_mel(f):
        return f / (200 / 3) if f < 1000 else 15 + np.log(f / 1000) / (np.log(6.4) / 27)

    def to_hz(m):
        return m * (200 / 3) if m < 15 else 1000 * np.exp((np.log(6.4) / 27) * (m - 15))

    return np.array([to_hz(m) for m in np.linspace(0, to_mel(SR / 2), n + 2)[1:-1]])


HZ = mel_hz(MELS)
LOW = HZ < 150


def read_table(path):
    with open(path) as f:
        return [line.split() for line in f if line.strip()]


def load_song(hx, mels, name):
    """Per bar: what was measured and what the annotators said. None with the reason when it cannot be used."""
    mel_file = os.path.join(mels, name + "-mel.npy")
    beat_file = os.path.join(hx, "dataset", "beats_and_downbeats", name + ".txt")
    seg_file = os.path.join(hx, "dataset", "segments", name + ".txt")
    if not all(os.path.exists(p) for p in (mel_file, beat_file, seg_file)):
        return None, "missing file"
    mel = np.load(mel_file, allow_pickle=False).astype(np.float64)
    rows = read_table(beat_file)
    downs = [float(r[0]) for r in rows if r[1] == "1"]
    if len(downs) < 16:
        return None, "fewer than 16 bars"
    length = mel.shape[1] * HOP / SR
    if downs[-1] > length:
        return None, "annotation longer than the spectrogram"
    segments = [(float(r[0]), re.sub(r"[^a-z]", "", r[1].lower())) for r in read_table(seg_file)]
    step = float(np.median(np.diff(downs)))
    edges = downs + [min(length, downs[-1] + step)]
    bars = []
    log = np.log10(mel + 1e-6)
    flux = np.concatenate([[0], np.maximum(np.diff(log, axis=1), 0).mean(axis=0)])
    frame_db = 10 * np.log10(mel.sum(axis=0) + 1e-9)
    groups = np.array_split(np.arange(MELS), 12)
    eight = np.array_split(np.arange(MELS), 8)
    for start, end in zip(edges, edges[1:]):
        a, b = int(start * SR / HOP), max(int(start * SR / HOP) + 1, int(end * SR / HOP))
        part = mel[:, a:b]
        if part.shape[1] == 0:
            break
        power = part.mean(axis=1)
        total = power.sum() + 1e-9
        bars.append({
            "start": start,
            "energy": 10 * np.log10(total),
            "low": 10 * np.log10(power[LOW].sum() + 1e-9),
            "flux": flux[a:b].mean(),
            "centroid": np.log2((power * HZ).sum() / total + 1),
            "spread": frame_db[a:b].std(),
            "colour": np.array([np.sqrt(power[g].sum()) for g in groups]),
            "band": np.array([np.sqrt(power[g].sum()) for g in eight]),
        })

    def label_at(t):
        current = None
        for at, label in segments:
            if at <= t:
                current = label
        return current or ""

    n = len(bars)
    starts = [b["start"] for b in bars]
    boundary = np.zeros(n, int)
    previous = None
    for at, label in segments:
        if label == "end" or at > edges[n]:
            continue
        i = int(np.argmin([abs(at - s) for s in starts]))
        if i > 0 and abs(at - starts[i]) <= step / 2 and previous is not None:
            boundary[i] = 1
        previous = label
    middle = [(edges[i] + edges[i + 1]) / 2 for i in range(n)]
    labels = [label_at(t) for t in middle]
    return {
        "name": name, "bars": bars, "boundary": boundary,
        "chorus": np.array([int(l.startswith("chorus")) for l in labels]),
        "outro": np.array([int(l.startswith("outro")) for l in labels]),
    }, None


def exit_from(chorus, outro, n):
    """MixPlanner P3: the end of the last chorus, else the start of the outro, else 16 bars before the end."""
    where = np.flatnonzero(chorus)
    if len(where):
        return int(where[-1]) + 1
    where = np.flatnonzero(outro)
    if len(where):
        return int(where[0])
    return max(0, n - 16)


# ---- The shipped rules (PhraseFinder, SectionLabeler), with 12 mel groups standing in for chroma. ----

def novelty(vectors):
    n = len(vectors)
    mean, dev = vectors.mean(axis=0), vectors.std(axis=0)
    normal = (vectors - mean) / np.maximum(dev, 0.5 * np.maximum(np.abs(mean), 0.1))
    apart = np.sqrt(((normal[:, None, :] - normal[None, :, :]) ** 2).mean(axis=2))
    out = np.zeros(n)
    for bar in range(n):
        past, nxt = range(max(0, bar - 4), bar), range(bar, min(n, bar + 4))
        if not len(past) or len(nxt) < 2:
            continue
        across = np.mean([apart[a, b] for a in past for b in nxt])
        within = [apart[a, b] for side in (past, nxt) for a in side for b in side if a < b]
        out[bar] = max(0, across - (np.mean(within) if within else 0))
    return out


def phrases(vectors):
    n = len(vectors)
    values = novelty(vectors)
    top = values.max() if n else 0
    peaks = []
    if top > 0:
        for i in range(1, n):
            if values[i] < 0.3 * top:
                continue
            around = range(max(0, i - 2), min(n - 1, i + 2) + 1)
            if all(values[j] < values[i] or (j >= i and values[j] == values[i]) for j in around):
                peaks.append(i)
    offset = max(range(4), key=lambda o: values[o::4].sum())
    grid = list(range(offset, n, 4))
    snapped = [min(grid, key=lambda g: abs(g - p)) for p in peaks]
    snapped = [g for g, p in zip(snapped, peaks) if abs(g - p) <= 1]
    return sorted(set(grid + snapped + [0, max(0, n - 1)])), sorted(set(snapped))


def similarity(a, b):
    size = np.sqrt((a * a).sum() * (b * b).sum())
    return float((a * b).sum() / size) if size > 1e-9 else 0


def rules(song, louder=2.0, alike=0.85, centred=False):
    bars = song["bars"]
    n = len(bars)
    energy = np.array([b["energy"] for b in bars])
    vectors = np.array([np.concatenate([b["colour"] / (b["colour"].max() + 1e-9), b["band"], [b["energy"]]])
                        for b in bars])
    grid, peaks = phrases(vectors)
    steps = [g for g in grid if 4 <= g <= n - 4 and abs(energy[g:g + 4].mean() - energy[g - 4:g].mean()) >= 2
             and not any(abs(p - g) < 4 for p in peaks)]
    edges = sorted(set([0] + [p for p in peaks + steps if 0 < p < n] + [n]))
    ranges = list(zip(edges, edges[1:]))
    median = np.sort(energy)[n // 2]
    loud = [energy[a:b].mean() for a, b in ranges]
    own = vectors[:, :12]
    if centred:
        # The rules fairly helped: log colours with the song's mean taken away tell its parts apart far better.
        own = np.log10(own + 1e-3)
        own = own - own.mean(axis=0)
    colour = [sum(own[i] for i in range(a, b)) for a, b in ranges]
    kinds = []
    for i in range(len(ranges)):
        repeats = any(j != i and similarity(colour[i], colour[j]) >= alike for j in range(len(ranges)))
        kinds.append("chorus" if loud[i] >= median + louder and repeats else "body")
    if kinds[0] != "chorus" and loud[0] < median:
        kinds[0] = "intro"
    choruses = [i for i, k in enumerate(kinds) if k == "chorus"]
    if choruses and choruses[-1] + 1 < len(ranges) and sum(b - a for a, b in ranges[choruses[-1] + 1:]) >= 2:
        for i in range(choruses[-1] + 1, len(ranges)):
            kinds[i] = "outro"
    boundary, chorus, outro = np.zeros(n, int), np.zeros(n, int), np.zeros(n, int)
    for (a, b), kind in zip(ranges, kinds):
        if a > 0:
            boundary[a] = 1
        if kind == "chorus":
            chorus[a:b] = 1
        if kind == "outro":
            outro[a:b] = 1
    return boundary, chorus, outro


# ---- The learned model. ----

def features(song):
    bars = song["bars"]
    n = len(bars)
    energy = np.array([b["energy"] for b in bars])
    low = np.array([b["low"] for b in bars])
    colour = np.log10(np.array([b["colour"] for b in bars]) + 1e-6)
    flux = np.array([b["flux"] for b in bars])
    centroid = np.array([b["centroid"] for b in bars])
    own = np.column_stack([
        energy - np.median(energy), low - np.median(low), flux - flux.mean(), centroid - centroid.mean(),
        [b["spread"] for b in bars], colour - colour.mean(axis=0),
    ])
    padded = np.pad(own, ((CONTEXT, CONTEXT), (0, 0)), mode="edge")
    stacked = np.hstack([padded[k:k + n] for k in range(2 * CONTEXT + 1)])
    unit = colour - colour.mean(axis=0)
    unit /= np.linalg.norm(unit, axis=1, keepdims=True) + 1e-9
    like = unit @ unit.T
    extra = []
    nov = novelty(np.column_stack([colour, energy]))
    for i in range(n):
        before = slice(max(0, i - 4), i) if i else slice(0, 1)
        after = slice(i, min(n, i + 4))
        far = [j for j in range(n) if abs(j - i) >= 8]
        extra.append([
            i / n, min(i, 64) / 64, min(n - 1 - i, 64) / 64, float(i % 4 == 0), float(i % 8 == 0),
            float((n - i) % 4 == 0), float((n - i) % 8 == 0),
            energy[after].mean() - energy[before].mean(), low[after].mean() - low[before].mean(),
            1 - float(like[before, after].mean()), nov[i],
            float(np.sort(like[i, far])[-4:].mean()) if len(far) >= 4 else 0,
        ])
    return np.hstack([stacked, np.array(extra)])


def pick(prob, threshold, gap=4):
    """Boundaries: the strongest bar within two on each side that reaches the threshold."""
    out = np.zeros(len(prob), int)
    for i in np.argsort(-prob):
        if prob[i] < threshold:
            break
        if i > 0 and not out[max(0, i - gap + 1):i + gap].any():
            out[i] = 1
    return out


def boundary_f1(truth, guess):
    hits = total_truth = total_guess = 0
    for t, g in zip(truth, guess):
        want = list(np.flatnonzero(t))
        total_truth += len(want)
        for i in np.flatnonzero(g):
            total_guess += 1
            near = [w for w in want if abs(w - i) <= 1]
            if near:
                hits += 1
                want.remove(min(near, key=lambda w: abs(w - i)))
    p, r = hits / max(1, total_guess), hits / max(1, total_truth)
    return 2 * p * r / max(1e-9, p + r)


def bar_scores(truth, guess):
    t, g = np.concatenate(truth), np.concatenate(guess)
    tp = int(((t == 1) & (g == 1)).sum())
    f1 = 2 * tp / max(1, t.sum() + g.sum())
    return f1, float((t == g).mean())


def exit_scores(songs, chorus, outro):
    """How often the leaving point is right within a bar, and how often it cuts the last chorus short."""
    close = early = 0
    for song, c, o in zip(songs, chorus, outro):
        n = len(song["bars"])
        want = exit_from(song["chorus"], song["outro"], n)
        got = exit_from(c, o, n)
        close += abs(got - want) <= 1
        early += got < want - 1
    return close / len(songs), early / len(songs)


def train(kind, x, y):
    if kind == "logistic":
        scaler = StandardScaler().fit(x)
        model = LogisticRegression(C=0.01, max_iter=2000).fit(scaler.transform(x), y)
        return (lambda z: model.predict_proba(scaler.transform(z))[:, 1]), (scaler, model)
    model = HistGradientBoostingClassifier(max_depth=3, max_iter=200, learning_rate=0.05,
                                           early_stopping=False, random_state=1).fit(x, y)
    return (lambda z: model.predict_proba(z)[:, 1]), model


def evaluate(kind, fit, val, test):
    """Trains the three targets, picks each threshold on the validation songs only, scores the held-out ones."""
    result, guesses = {}, {}
    for target in ("boundary", "chorus", "outro"):
        predict, _ = train(kind, np.vstack([s["x"] for s in fit]), np.concatenate([s[target] for s in fit]))
        on_val = [predict(s["x"]) for s in val]
        grid = np.arange(0.1, 0.61, 0.05)
        if target == "boundary":
            best = max(grid, key=lambda t: boundary_f1([s[target] for s in val], [pick(p, t) for p in on_val]))
            guesses[target] = [pick(predict(s["x"]), best) for s in test]
            result["boundary_f1"] = boundary_f1([s[target] for s in test], guesses[target])
        else:
            best = max(grid, key=lambda t: bar_scores([s[target] for s in val],
                                                      [(p >= t).astype(int) for p in on_val])[0])
            guesses[target] = [(predict(s["x"]) >= best).astype(int) for s in test]
            result[target + "_f1"], result[target + "_accuracy"] = bar_scores(
                [s[target] for s in test], guesses[target])
    result["exit_within_1_bar"], result["exit_cuts_chorus"] = exit_scores(test, guesses["chorus"], guesses["outro"])
    return result


def main():
    hx, mels = sys.argv[1], sys.argv[2]
    with open(os.path.join(hx, "dataset", "metadata.csv")) as f:
        meta = list(csv.DictReader(f))
    songs, skipped, seen = [], {}, set()
    for row in meta:
        name = row["File"]
        artist = re.split(r"\s+(?:feat|ft|featuring)\b|[,&]", row["Artist"].lower())[0].strip()
        key = (artist, re.sub(r"[^a-z0-9]", "", row["Title"].lower()))
        if row["Time Signature"] != "4|4":
            reason, song = "not 4/4", None
        elif key in seen:
            reason, song = "duplicate", None
        else:
            song, reason = load_song(hx, mels, name)
        if song is None:
            skipped[reason] = skipped.get(reason, 0) + 1
            continue
        seen.add(key)
        song["artist"] = artist
        song["x"] = features(song)
        songs.append(song)
    artists = sorted({s["artist"] for s in songs})
    order = np.random.RandomState(2024).permutation(len(artists))
    test_artists = {artists[i] for i in order[:len(artists) // 5]}
    val_artists = {artists[i] for i in order[len(artists) // 5:len(artists) // 5 + len(artists) * 12 // 100]}
    test = [s for s in songs if s["artist"] in test_artists]
    val = [s for s in songs if s["artist"] in val_artists]
    fit = [s for s in songs if s["artist"] not in test_artists | val_artists]
    print(f"used {len(songs)} songs: train {len(fit)}, validation {len(val)}, held out {len(test)}; "
          f"skipped {skipped}; features per bar {songs[0]['x'].shape[1]}; "
          f"held-out bars {sum(len(s['bars']) for s in test)}")

    by_rule = [rules(s) for s in test]
    score = {"boundary_f1": boundary_f1([s["boundary"] for s in test], [r[0] for r in by_rule])}
    score["chorus_f1"], score["chorus_accuracy"] = bar_scores([s["chorus"] for s in test], [r[1] for r in by_rule])
    score["outro_f1"], score["outro_accuracy"] = bar_scores([s["outro"] for s in test], [r[2] for r in by_rule])
    score["exit_within_1_bar"], score["exit_cuts_chorus"] = exit_scores(
        test, [r[1] for r in by_rule], [r[2] for r in by_rule])
    show = lambda title, s: print(title, " ".join(f"{k}={v:.3f}" for k, v in s.items()), flush=True)
    show("rules   ", score)
    # The rules with their two thresholds chosen on the same validation songs as the model's.
    def chorus_on_val(p):
        return bar_scores([s["chorus"] for s in val], [rules(s, *p)[1] for s in val])[0]
    best = max([(k, a, c) for k in (-1, 0, 0.5, 1, 2, 3) for a in (0.3, 0.5, 0.7, 0.85, 0.95)
                for c in (False, True)], key=chorus_on_val)
    tuned = [rules(s, *best) for s in test]
    score = {"boundary_f1": boundary_f1([s["boundary"] for s in test], [r[0] for r in tuned])}
    score["chorus_f1"], score["chorus_accuracy"] = bar_scores([s["chorus"] for s in test], [r[1] for r in tuned])
    score["outro_f1"], score["outro_accuracy"] = bar_scores([s["outro"] for s in test], [r[2] for r in tuned])
    score["exit_within_1_bar"], score["exit_cuts_chorus"] = exit_scores(
        test, [r[1] for r in tuned], [r[2] for r in tuned])
    show("tuned   ", score)
    print("tuned rules use louder, alike, centred =", best)
    # Guessing nothing: how much of the per-bar accuracy is free.
    blank = [np.zeros(len(s["bars"]), int) for s in test]
    print(f"nothing  chorus_accuracy={bar_scores([s['chorus'] for s in test], blank)[1]:.3f} "
          f"exit_within_1_bar={exit_scores(test, blank, blank)[0]:.3f}")
    for kind in ("logistic", "boosting"):
        show(kind.ljust(8), evaluate(kind, fit, val, test))
    for share in (0.1, 0.25, 0.5, 0.75, 1.0):
        part = [fit[i] for i in np.random.RandomState(7).permutation(len(fit))[:int(len(fit) * share)]]
        show(f"curve {int(share * 100):3d}%", evaluate("logistic", part, val, test))


if __name__ == "__main__":
    main()
