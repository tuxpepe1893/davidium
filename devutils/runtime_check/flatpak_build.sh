#!/bin/bash
# Local helper: the sandbox's proxy and CA for the Flatpak build container.
export DAVIDIUM_FLATPAK_DOCKER_ARGS="--network host -e HTTPS_PROXY=$HTTPS_PROXY -e https_proxy=$HTTPS_PROXY -v /root/.ccr/ca-bundle.crt:/ca.pem:ro -e SSL_CERT_FILE=/ca.pem -e CURL_CA_BUNDLE=/ca.pem -e GIT_SSL_CAINFO=/ca.pem -e REQUESTS_CA_BUNDLE=/ca.pem"
exec nice -n 10 /home/user/davidium/flatpak/build-flatpak.sh "$@"
