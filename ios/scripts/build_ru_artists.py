#!/usr/bin/env python3
"""Builds PrivacyMusic/Resources/ru-artists.json: musicians and groups from Russia that Wikidata (CC0) knows with a
YouTube channel. Run by the CI job `ru-list` (workflow input ruList); the app itself never asks Wikidata anything."""
import json, sys, time, urllib.parse, urllib.request

ENDPOINT = "https://query.wikidata.org/sparql"
# Q5 human, Q159 Russia; Q639669 musician (with singer, rapper … below it); Q215380 musical group.
QUERIES = [
    """SELECT ?item ?channel ?label WHERE {
  ?item wdt:P31 wd:Q5; wdt:P27 wd:Q159; wdt:P2397 ?channel; wdt:P106/wdt:P279* wd:Q639669.
  OPTIONAL { ?item rdfs:label ?label. FILTER(LANG(?label) IN ("ru", "uk", "en")) }
}""",
    """SELECT ?item ?channel ?label WHERE {
  ?item wdt:P31/wdt:P279* wd:Q215380; wdt:P495 wd:Q159; wdt:P2397 ?channel.
  OPTIONAL { ?item rdfs:label ?label. FILTER(LANG(?label) IN ("ru", "uk", "en")) }
}""",
]


def run(query):
    url = ENDPOINT + "?" + urllib.parse.urlencode({"query": query, "format": "json"})
    request = urllib.request.Request(url, headers={"User-Agent": "PrivacyMusic-list-builder/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=120) as answer:
                return json.load(answer)["results"]["bindings"]
        except Exception as error:  # noqa: BLE001 - retried, then reported
            if attempt == 2:
                sys.exit(f"error: Wikidata query failed: {error}")
            time.sleep(30)


def main():
    artists = {}
    for query in QUERIES:
        for row in run(query):
            entry = artists.setdefault((row["item"]["value"], row["channel"]["value"]), set())
            if "label" in row:
                entry.add(row["label"]["value"])
    result = sorted(({"c": channel, "n": sorted(names)} for (_, channel), names in artists.items()),
                    key=lambda artist: artist["c"])
    if len(result) < 100:
        sys.exit(f"error: only {len(result)} artists, the query is probably broken")
    with open(sys.argv[1], "w", encoding="utf-8") as out:
        json.dump(result, out, ensure_ascii=False, separators=(",", ":"))
        out.write("\n")
    print(f"{len(result)} artists")


if __name__ == "__main__":
    main()
