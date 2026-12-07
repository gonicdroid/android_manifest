# Unified Android / LineageOS 17.1 - 20.0 build image (Exynos 7870)
FROM ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive

# 1. Install standard AOSP / LineageOS (Android 10-13), kernel, and signing dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    bc \
    bison \
    build-essential \
    ca-certificates \
    ccache \
    curl \
    flex \
    g++-multilib \
    gcc-multilib \
    git \
    git-lfs \
    gnupg \
    gperf \
    imagemagick \
    kmod \
    lib32ncurses5-dev \
    lib32readline-dev \
    lib32z1-dev \
    libelf-dev \
    libgl1-mesa-dev \
    liblz4-tool \
    libncurses5 \
    libncurses5-dev \
    libsdl1.2-dev \
    libssl-dev \
    libtinfo5 \
    libx11-dev \
    libxml-simple-perl \
    libxml2 \
    libxml2-utils \
    locales \
    lzop \
    nano \
    openjdk-11-jdk \
    pngcrush \
    python-is-python3 \
    python2 \
    python3 \
    rsync \
    schedtool \
    squashfs-tools \
    sudo \
    unzip \
    x11proto-core-dev \
    xsltproc \
    zip \
    zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

# 2. Configure UTF-8 locale (required by Soong/AOSP)
RUN locale-gen en_US.UTF-8

# 3. Install Google repo tool
RUN curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o /usr/local/bin/repo \
    && chmod a+x /usr/local/bin/repo

# 4. Create non-root builder user aligned with host UID/GID (default 1000:1000)
ARG USER_ID=1000
ARG GROUP_ID=1000
RUN groupadd -g ${GROUP_ID} builder \
    && useradd -u ${USER_ID} -g builder -m -s /bin/bash builder \
    && echo "builder ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers \
    && mkdir -p /home/builder/android /home/builder/.ccache /home/builder/output \
    && chown -R builder:builder /home/builder

# 5. Persistent environment (compressed ccache + fixed host/user to avoid full rebuilds)
ENV LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8 \
    USE_CCACHE=1 \
    CCACHE_EXEC=/usr/bin/ccache \
    CCACHE_DIR=/home/builder/.ccache \
    CCACHE_COMPRESS=1 \
    CCACHE_COMPRESSLEVEL=6 \
    BUILD_HOSTNAME=gonicrzn \
    KBUILD_BUILD_HOST=gonicrzn \
    KBUILD_BUILD_USER=gonic \
    USER=builder

USER builder
WORKDIR /home/builder/android

CMD ["/bin/bash"]
