#!/bin/bash
# ui-pictures-publish.sh <folder of a journeys run's screenshots>
# Puts a UI journeys run's step screenshots on the repo's one pr-pictures branch under ui-journeys/<branch>/<test>/, in the place of
# that branch's last run: JPEG, at most 1600 px wide, named by step from the result bundle's manifest. A review reads them there when
# it cannot download the run's artifacts. Needs GH_TOKEN with contents write, GITHUB_REPOSITORY, GITHUB_REF_NAME and GITHUB_SHA (set by
# Actions), and ImageMagick. Used by .github/workflows/ui.yml.
set -euo pipefail
source=$1
branch=${GITHUB_REF_NAME//[^A-Za-z0-9._-]/-}
magick=$(command -v magick || command -v convert) || { echo "ui pictures: ImageMagick is missing"; exit 1; }
work=$(mktemp -d) small=$(mktemp -d)

python3 -I - "$source" > "$small/list" <<'PY'
import json, pathlib, re, sys
def safe(text): return re.sub(r"[^A-Za-z0-9._-]+", "-", text).strip("-.")[:80] or "step"
for manifest in sorted(pathlib.Path(sys.argv[1]).rglob("manifest.json")):
    for test in json.loads(manifest.read_text()):
        for number, shot in enumerate(test.get("attachments", []), 1):
            file = manifest.parent / shot["exportedFileName"]
            if file.suffix.lower() != ".png" or not file.is_file(): continue
            # "03-spots_0_1A2B….png": the step's own name, without the index and id xcresulttool adds.
            step = re.sub(r"_\d+_[0-9A-F-]{36}$", "", pathlib.Path(shot.get("suggestedHumanReadableName", "")).stem)
            print(file, "%s/%02d-%s.jpg" % (safe(test.get("testIdentifier", "test").replace("()", "")), number, safe(step)), sep="\t")
PY
count=$(wc -l < "$small/list" | tr -d ' ')
[ "$count" -gt 0 ] || { echo "ui pictures: the run has no screenshots"; exit 0; }

remote="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
git clone -q --depth 1 --branch pr-pictures "$remote" "$work"
to="$work/ui-journeys/$branch"
rm -rf "${to:?}"
while IFS=$'\t' read -r file name; do
  mkdir -p "$to/$(dirname "$name")"
  "$magick" "$file" -resize '1600x>' -quality 82 "$to/$name"
done < "$small/list"
# On the clone, so that the rebase of a retried push has a committer too.
git -C "$work" config user.name "github-actions[bot]"
git -C "$work" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git -C "$work" add -A
git -C "$work" commit -q -m "UI journeys of $branch at ${GITHUB_SHA:0:8}"
for attempt in 1 2 3 4; do
  git -C "$work" push -q origin HEAD:pr-pictures && break
  [ $attempt = 4 ] && { echo "ui pictures: could not push pr-pictures"; exit 1; }
  sleep $((attempt * 3))
  git -C "$work" pull -q --rebase origin pr-pictures
done
echo "ui pictures: $count on pr-pictures/ui-journeys/$branch"
