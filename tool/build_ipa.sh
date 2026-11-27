#!/usr/bin/env bash
# Build de tienda iOS, limpio y verificado.
#
# Uso:  ADMOB_REWARDED_IOS=ca-app-pub-XXXX/YYYY tool/build_ipa.sh   (tienda)
#       TESTFLIGHT=1 tool/build_ipa.sh                            (solo TestFlight, anuncios de prueba)
#
# 1. Frena si faltan los IDs reales de AdMob (un build con IDs de prueba
#    muestra anuncios de prueba en producción).
# 2. flutter clean completo: Flutter cachea frameworks de native assets en
#    build/ y .dart_tool; si lo último fue para el simulador, ese binario se
#    cuela en el IPA y Transporter lo rechaza (409, "Invalid executable").
# 3. Compila el IPA y revisa cada framework: solo arm64 y LC_BUILD_VERSION
#    platform 2 o LC_VERSION_MIN_IPHONEOS (iOS de dispositivo).
set -euo pipefail
cd "$(dirname "$0")/.."

TEST_APP_ID="ca-app-pub-3940256099942544"
fail() { echo "ERROR: $*" >&2; exit 1; }

DEFINES=()
if [[ "${TESTFLIGHT:-}" == "1" ]]; then
  # Build solo para TestFlight: anuncios de prueba de Google (sin IDs reales).
  # NUNCA mandes este build a revisión de App Store.
  echo "AVISO: build de TestFlight con anuncios de PRUEBA. No lo envíes a revisión."
else
  [[ -n "${ADMOB_REWARDED_IOS:-}" ]] || fail "falta ADMOB_REWARDED_IOS (bloque rewarded real de AdMob). Para TestFlight: TESTFLIGHT=1 tool/build_ipa.sh"
  [[ "$ADMOB_REWARDED_IOS" != "$TEST_APP_ID"* ]] || fail "ADMOB_REWARDED_IOS es el ID de prueba de Google."
  if /usr/libexec/PlistBuddy -c "Print :GADApplicationIdentifier" ios/Runner/Info.plist | grep -q "$TEST_APP_ID"; then
    fail "ios/Runner/Info.plist tiene el GADApplicationIdentifier de prueba de Google."
  fi
  DEFINES+=(--dart-define=ADMOB_REWARDED_IOS="$ADMOB_REWARDED_IOS")
fi

echo "Versión: $(grep -E '^version:' pubspec.yaml) (¿subiste el +build?)"

flutter clean
flutter pub get
flutter build ipa --release ${DEFINES[@]+"${DEFINES[@]}"}

APP="build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app"
[[ -d "$APP/Frameworks" ]] || fail "no encuentro $APP/Frameworks"

bad=0
for fw in "$APP"/Frameworks/*.framework; do
  name="$(basename "$fw" .framework)"
  bin="$fw/$name"
  archs="$(lipo -archs "$bin")"
  loads="$(otool -l "$bin")"
  platforms="$(awk '/LC_BUILD_VERSION/{f=1} f&&/platform/{print $2; f=0}' <<<"$loads" | sort -u | tr '\n' ' ')"
  # Los frameworks compilados con deployment target viejo (absl, grpc…) traen
  # LC_VERSION_MIN_IPHONEOS en vez de LC_BUILD_VERSION: también es dispositivo.
  if [[ -z "$platforms" ]] && grep -q LC_VERSION_MIN_IPHONEOS <<<"$loads" \
      && ! grep -q LC_VERSION_MIN_IPHONESIMULATOR <<<"$loads"; then
    platforms="2 "
  fi
  if [[ "$archs" != "arm64" || "$platforms" != "2 " ]]; then
    echo "MAL  $name: archs=[$archs] platform=[$platforms]" >&2
    bad=1
  else
    echo "ok   $name"
  fi
done
[[ $bad -eq 0 ]] || fail "hay frameworks que no son de dispositivo iOS; no subas este IPA."

echo "IPA listo: $(ls build/ios/ipa/*.ipa)"
