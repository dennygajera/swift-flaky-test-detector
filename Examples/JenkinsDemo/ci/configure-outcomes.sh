#!/bin/sh
set -eu

if [ "$#" -ne 5 ]; then
    echo "Usage: configure-outcomes.sh LOGIN PAYMENT SEARCH PROFILE SETTINGS (true or false)" >&2
    exit 2
fi

for outcome in "$@"; do
    case "$outcome" in
        true|false) ;;
        *) echo "Expected true or false, got $outcome" >&2; exit 2 ;;
    esac
done

demo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cat > "$demo_dir/Sources/DemoApp/DemoOutcomes.swift" <<EOF
public enum DemoOutcomes {
    public static let login = $1
    public static let payment = $2
    public static let search = $3
    public static let profile = $4
    public static let settings = $5
}
EOF
