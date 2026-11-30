FROM ubuntu:22.04

LABEL Description="KDE Krita arm64 AppImage build base (mirrors krita-appimage-2204)"

USER root

ENV TZ=Etc/UTC
ENV DEBIAN_FRONTEND=noninteractive
RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone

# GitHub-hosted Ubuntu runners run the job as UID 1001 and mount the
# workspace with that owner.  Matching it lets checkout and the Actions
# caches work without the container-jobs' --user root workaround.
RUN useradd -d /home/appimage/ -u 1001 --user-group --create-home -G video appimage

COPY build.sh /var/lib/ci-files/
RUN chmod +x /var/lib/ci-files/build.sh && /var/lib/ci-files/build.sh && apt-get -qq clean

RUN dbus-uuidgen > /etc/machine-id
RUN mkdir /tmp/.X11-unix/ && chown root:root /tmp/.X11-unix/ && chmod 1777 /tmp/.X11-unix/
RUN mkdir /var/run/sshd/
RUN locale-gen en_US en_US.UTF-8 en_NZ.UTF-8

USER appimage
WORKDIR /home/appimage
