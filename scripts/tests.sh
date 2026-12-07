#!/bin/zsh
# Lance les tests de WorkTimer en une commande.
#
#   scripts/tests.sh                 tests unitaires + tests d'interface
#   scripts/tests.sh unit            tests unitaires seulement
#   scripts/tests.sh ui              tests d'interface seulement
#   scripts/tests.sh ui --only EntryCheckUITests --only TimesheetUITests
#   scripts/tests.sh ui --perf       ajoute les mesures de performance (lentes)
#
# Options :
#   --only CLASSE[/test]   ne lance que cette classe (ou ce test) ; répétable
#   --workers N            simulateurs en parallèle pour l'interface (défaut 4)
#   --no-build             réutilise la dernière compilation
#   --perf                 lance aussi testLaunchPerformance et testTabSwitchingPerformance
#
# Variables : WORKTIMER_SIMULATOR (défaut « iPhone 18 Pro »).
# La compilation est gardée dans ~/Library/Developer/Xcode/DerivedData/WorkTimer-tests,
# qui survit à un redémarrage, contrairement aux dossiers temporaires.

set -u
setopt pipefail

REPO="${0:A:h:h}"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/WorkTimer-tests"
RESULTS="$DERIVED/results"
SIMULATOR="${WORKTIMER_SIMULATOR:-iPhone 18 Pro}"
DESTINATION="platform=iOS Simulator,name=$SIMULATOR"

suite="all"
workers=4
build=1
perf=0
only=()

while (( $# > 0 )); do
  case "$1" in
    unit|ui|all) suite="$1" ;;
    --only) shift; only+=("$1") ;;
    --workers) shift; workers="$1" ;;
    --no-build) build=0 ;;
    --perf) perf=1 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Option inconnue : $1 (voir --help)" >&2; exit 2 ;;
  esac
  shift
done

if (( perf )) && [[ "$suite" == unit ]]; then
  echo "--perf ne concerne que les tests d'interface (ui ou all)" >&2; exit 2
fi

# Chaque --only doit viser la suite demandée : sinon xcodebuild lancerait toute une cible.
for item in "${only[@]}"; do
  case "$suite/$item" in
    unit/WorkTimerUITests/*|ui/WorkTimerTests/*)
      echo "--only $item ne fait pas partie de la suite « $suite »" >&2; exit 2 ;;
    all/WorkTimerTests/*|all/WorkTimerUITests/*|unit/*|ui/*) ;;
    *)
      echo "--only $item : précisez « unit » ou « ui », ou écrivez WorkTimerTests/… ou WorkTimerUITests/…" >&2; exit 2 ;;
  esac
done

cd "$REPO" || exit 1
mkdir -p "$RESULTS"
stamp="$(date '+%Y%m%d-%H%M%S')"
common=(-project WorkTimer.xcodeproj -scheme WorkTimer -destination "$DESTINATION" -derivedDataPath "$DERIVED")

elapsed() {
  local seconds=$(( SECONDS - $1 ))
  printf '%d min %02d s' $(( seconds / 60 )) $(( seconds % 60 ))
}

# Résumé lu dans le fichier de résultats : fiable en série comme en parallèle,
# où xcodebuild n'écrit plus « Executed N tests » dans son journal.
summarize() {
  local bundle="$1" log="$2"
  if [[ -d "$bundle" ]] && xcrun xcresulttool get test-results summary --path "$bundle" > "$bundle.summary.json" 2>/dev/null; then
    python3 -I - "$bundle.summary.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(f"{d.get('passedTests', 0)} réussis, {d.get('failedTests', 0)} en échec, "
      f"{d.get('skippedTests', 0)} ignorés sur {d.get('totalTestCount', 0)}")
for f in d.get("testFailures", []):
    text = " ".join(f.get("failureText", "").split())[:200]
    print(f"✗ {f.get('targetName', '')}/{f.get('testIdentifierString', '')} : {text}")
PY
    rm -f "$bundle.summary.json"
  else
    # Pas de résultats (plantage avant les tests) : les erreurs du journal.
    grep -E "error:|\*\* (TEST|BUILD)" "$log" | tail -15
  fi
}

if (( build )); then
  start=$SECONDS
  echo "▸ Compilation pour les tests…"
  if ! xcodebuild build-for-testing "${common[@]}" -quiet > "$RESULTS/build-$stamp.log" 2>&1; then
    echo "✗ Échec de compilation (journal : $RESULTS/build-$stamp.log)"
    grep -E "error:" "$RESULTS/build-$stamp.log" | head -20
    exit 1
  fi
  echo "  compilé en $(elapsed $start)"
fi

failed=0

run_tests() {
  local name="$1"; shift
  local bundle="$RESULTS/$name-$stamp.xcresult"
  local log="$RESULTS/$name-$stamp.log"
  local start=$SECONDS
  echo "▸ Tests $name…"
  if xcodebuild test-without-building "${common[@]}" -resultBundlePath "$bundle" "$@" > "$log" 2>&1; then
    echo "  ✓ réussis en $(elapsed $start)"
  else
    failed=1
    echo "  ✗ échecs en $(elapsed $start)"
  fi
  summarize "$bundle" "$log" | sed 's/^/    /'
  echo "  résultats : $bundle"
}

selection() {
  local target="$1"
  local args=()
  for item in "${only[@]}"; do
    case "$item" in
      "$target"/*) args+=("-only-testing:$item") ;;
      WorkTimerTests/*|WorkTimerUITests/*) ;;
      *) args+=("-only-testing:$target/$item") ;;
    esac
  done
  # Sans --only : toute la cible. Avec des --only qui visent l'autre cible : rien.
  (( ${#args} == 0 && ${#only} == 0 )) && args=("-only-testing:$target")
  print -r -- "${args[@]}"
}

unit_selection="$(selection WorkTimerTests)"
ui_selection="$(selection WorkTimerUITests)"

if [[ ( "$suite" == unit || "$suite" == all ) && -n "$unit_selection" ]]; then
  # StoreManagerCommerceTests reste figée sur simulateur (AppStore.sync attend Apple).
  run_tests unit ${(z)unit_selection} \
    -skip-testing:WorkTimerTests/StoreManagerCommerceTests \
    -parallel-testing-enabled YES
fi

if [[ ( "$suite" == ui || "$suite" == all ) && -n "$ui_selection" ]]; then
  # Une copie du simulateur par processus ; les classes de tests s'y répartissent.
  (( perf )) && export TEST_RUNNER_WORKTIMER_PERF_TESTS=1
  run_tests ui ${(z)ui_selection} \
    -parallel-testing-enabled YES \
    -parallel-testing-worker-count "$workers" \
    -maximum-parallel-testing-workers "$workers"
fi

exit $failed
