# Learning where a song's parts are (PLAN-ios-mix2 L1)

Data: the Harmonix Set (github urinieto/harmonixset, annotations MIT) and the mel spectrograms its README links
(licence inside the archive: MIT-like, "no reverse engineering"). No audio. Neither is committed here.

    python3 train.py <harmonixset> <melspecs>

Needs numpy and scikit-learn.

## Result, 24.12
863 of 912 songs used (22 not 4/4, 25 duplicates, 2 longer than their spectrogram). Split by artist: 625 train,
94 validation (thresholds), 144 held out (13 771 bars). 165 features a bar.

| held out | rules | rules, tuned | logistic | boosting |
|---|---|---|---|---|
| section boundary F1 (±1 bar) | 0.509 | 0.509 | 0.625 | 0.670 |
| chorus F1 | 0.093 | 0.550 | 0.664 | 0.675 |
| leaving point within 1 bar | 13 % | 31 % | 41 % | 40 % |
| last chorus cut short | 72 % | 20 % | 22 % | 25 % |

Learning curve (logistic): boundary F1 0.58 → 0.61 → 0.60 → 0.62 → 0.63 at 10/25/50/75/100 %, the leaving
point stays near 40 %: saturated for these features.

**Not put into the app.** The "rules" here are a copy of PhraseFinder and SectionLabeler with 12 mel groups in
place of chroma, on the annotators' downbeats; the phone's rules see real chroma, so this does not show the model
beats them. It would also need the same mel features computed on the phone.
