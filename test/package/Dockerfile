ARG UBUNTU_VERSION=24.04
FROM ubuntu:${UBUNTU_VERSION} AS build

ARG UBUNTU_VERSION
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    autoconf automake build-essential debhelper devscripts

WORKDIR /build/backupninja
COPY . .
RUN bash test/package/ubuntu.sh "$UBUNTU_VERSION"

FROM scratch
COPY --from=build /output/ /
