#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

generator() {
  local version="$1" sha256="$2"
  local jar="$HOME/.cache/openapi-generator/openapi-generator-cli-$version.jar"
  if [ ! -f "$jar" ]; then
    mkdir -p "$(dirname "$jar")"
    curl --fail --silent --show-error --location --output "$jar" \
      "https://repo.maven.apache.org/maven2/org/openapitools/openapi-generator-cli/$version/openapi-generator-cli-$version.jar"
  fi
  sha256sum --check --quiet <<< "$sha256  $jar"
  echo "$jar"
}

generate_go() {
  local jar output=internal/gen/server
  jar="$(generator 7.19.0 3d8140c691410e0004b1bb9b1e431c1293734830f30d6d5922f8e5dbf2e42e19)"
  cd go-server
  cp "$output/.openapi-generator/FILES" "$work_dir/go-files"
  mise exec -- oapi-codegen --config=internal/gen/api/oapi-codegen.yaml ../api/openapi.yaml
  (cd internal/db && mise exec -- sqlc generate)
  java -jar "$jar" generate -i ../api/openapi.yaml -g go-server -t generator-templates -o "$output" \
    --additional-properties router=chi,packageName=genserver,outputAsLibrary=true,onlyInterfaces=true,hideGenerationTimestamp=true,sourceFolder=. \
    >"$work_dir/go.log" 2>&1 || { cat "$work_dir/go.log" >&2; return 1; }
  comm -23 <(sort "$work_dir/go-files") <(sort "$output/.openapi-generator/FILES") |
    while IFS= read -r stale; do rm -f "${output:?}/$stale"; done
  mise exec -- gofmt -w "$output"
}

generate_dart_client() {
  local jar output="$work_dir/dart"
  jar="$(generator 7.9.0 f0cb7839a2ead9040b204519b03f1473b39c7725fd1f43134bb550515cb3dbee)"
  cd flutter
  java -jar "$jar" generate -i ../api/openapi.yaml -g dart -t generator-templates -o "$output" \
    --global-property modelTests=false,apiTests=false --skip-validate-spec \
    >"$work_dir/dart.log" 2>&1 || { cat "$work_dir/dart.log" >&2; return 1; }
  mise exec -- bash ../.github/scripts/normalize-openapi-generated.sh "$output" api
  (cd "$output" && find . -type f ! -name pubspec.yaml ! -name .gitignore ! -path './test/*' | sort) > "$work_dir/new"
  (cd api && git ls-files | sed 's#^#./#' | grep -v -E '^\./(pubspec\.(yaml|lock)|\.gitignore|test/.*)$' | sort) > "$work_dir/old"
  comm -23 "$work_dir/old" "$work_dir/new" | while IFS= read -r stale; do rm -f "api/$stale"; done
  tar -C "$output" -cf - -T "$work_dir/new" | tar -C api -xf -
}

generate_dart_sources() {
  mise run flutter-setup
  cd flutter
  mise exec -- dart run build_runner build --delete-conflicting-outputs >"$work_dir/build_runner.log" 2>&1 ||
    { cat "$work_dir/build_runner.log" >&2; return 1; }
}

case "${1:-all}" in
  go) (generate_go) ;;
  flutter) (generate_dart_client); (generate_dart_sources) ;;
  all)
    (generate_go) & go_job=$!
    (generate_dart_client); (generate_dart_sources)
    wait "$go_job"
    ;;
  *) echo "usage: $0 [go|flutter|all]" >&2; exit 2 ;;
esac
