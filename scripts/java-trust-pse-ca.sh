#!/usr/bin/env bash
# Imports the PSE CA into the JVM truststore so Maven/Gradle trust the intercepting proxy.
# Safe to run more than once. Does nothing if there is no CA or no keytool.
set -u
CA="${PSE_CA_CERT_PATH:-/etc/ssl/certs/pse.pem}"
[ -s "$CA" ] || { echo "java-trust: no PSE CA at $CA, skipping"; exit 0; }
command -v keytool >/dev/null 2>&1 || { echo "java-trust: keytool not found, skipping"; exit 0; }

JH="${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}"
for ks in "$JH/lib/security/cacerts" "$JH/jre/lib/security/cacerts"; do
  if [ -f "$ks" ]; then
    SUDO=""; [ -w "$ks" ] || SUDO="$(command -v sudo || true)"
    $SUDO keytool -delete -alias invisirisk-pse -keystore "$ks" -storepass changeit >/dev/null 2>&1 || true
    $SUDO keytool -importcert -noprompt -alias invisirisk-pse -file "$CA" -keystore "$ks" -storepass changeit \
      && echo "java-trust: imported $CA into $ks"
    exit 0
  fi
done
echo "java-trust: no cacerts found under $JH"
