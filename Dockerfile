ARG BASE_IMAGE=cgr.dev/chainguard/wolfi-base:latest

#=============#
# Build Stage #
#=============#
FROM ${BASE_IMAGE} AS build_prowlarr
LABEL stage=build

WORKDIR /build

RUN --mount=type=cache,target=/var/cache,sharing=locked apk upgrade && apk add bash ca-certificates curl jq

SHELL ["/bin/bash", "-c"]

# Fetch the pinned release (verified by sha256), extract, and strip the built-in
# updater: updates come from rebuilding the image, never from Prowlarr itself.
# Prowlarr only reads package_info from the parent of a startup folder named bin.
# Its branch (master, develop, ...) is taken from the release asset's name.
RUN --mount=type=bind,source=.github/dependency-versions.json,target=/build/dv.json \
    --mount=type=bind,source=scripts/fetch-dep.sh,target=/usr/local/bin/fetch-dep <<ENDRUN
set -uex
umask 0022
fetch-dep prowlarr prowlarr/bin
rm -rf prowlarr/bin/Prowlarr.Update
branch=$(jq -er '.prowlarr.url' dv.json | sed -nE 's#.*/Prowlarr\.([a-z]+)\.[0-9.]+\.linux-core-x64\.tar\.gz$#\1#p')
test -n "${branch}"
printf 'UpdateMethod=docker\nBranch=%s\nPackageAuthor=selfbuilt\n' "${branch}" > prowlarr/package_info
ENDRUN

#===============#
# Runtime Stage #
#===============#
FROM ${BASE_IMAGE} AS prowlarr
ARG SOURCE_DATE_EPOCH=0

# Runtime packages, verified against the release's native libraries:
#   libstdc++               NEEDED by the .NET host/runtime (pulls in libgcc)
#   libicu79                dlopen'd by System.Globalization.Native
#   openssl-4.0-libssl      dlopen'd by System.Security.Cryptography.Native.OpenSsl
#   ca-certificates-bundle  TLS certificate validation
RUN --mount=type=cache,target=/var/cache,sharing=locked \
    --mount=type=bind,from=build_prowlarr,source=/build/prowlarr,target=/mnt/prowlarr \
    --mount=type=bind,source=files,target=/mnt/files <<ENDRUN
set -uex
umask 0022
apk add --no-interactive ca-certificates-bundle libicu79 libstdc++ openssl-4.0-libssl
mkdir -p /opt/prowlarr
cp -a /mnt/prowlarr/. /opt/prowlarr
cp -a /mnt/files/. /
find /entry.d -type f -regex '.*\.\(sh\|envsh\)$' -print0 | xargs -r0 chmod +x
chmod +x /entry.sh
mkdir -p /config
chmod 700 /config
chown nonroot:nonroot /config
find / -xdev -exec touch -hd "@${SOURCE_DATE_EPOCH}" {} + || true
ENDRUN

ENV APP_BIN=Prowlarr \
    HOME=/config \
    XDG_CONFIG_HOME=/config \
    PROWLARR__SERVER__PORT=9696 \
    PROWLARR__SERVER__URLBASE= \
    PROWLARR__LOG__ANALYTICSENABLED=False
EXPOSE 9696
VOLUME [ "/config" ]
USER nonroot
ENTRYPOINT [ "/entry.sh" ]
CMD [ "/opt/prowlarr/bin/Prowlarr", "-nobrowser", "-data=/config" ]
