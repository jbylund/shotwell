# shotwell-bench:p8prof: shotwell-bench:p8 with perf, elfutils (eu-stack) and the debug symbols of the libraries on
# the main thread's path (from ddebs.ubuntu.com); a package that the archive does not have is named and skipped
FROM shotwell-bench:p8
RUN apt-get update && apt-get install -y --no-install-recommends linux-perf elfutils binutils ubuntu-dbgsym-keyring && rm -rf /var/lib/apt/lists/*
RUN . /etc/os-release && echo "deb http://ddebs.ubuntu.com $VERSION_CODENAME main restricted universe multiverse" > /etc/apt/sources.list.d/ddebs.list \
 && echo "deb http://ddebs.ubuntu.com $VERSION_CODENAME-updates main restricted universe multiverse" >> /etc/apt/sources.list.d/ddebs.list \
 && apt-get update \
 && for p in libglib2.0-0t64-dbgsym libsqlite3-0-dbgsym libgtk-4-1-dbgsym libc6-dbgsym libgee-0.8-2-dbgsym libcairo2-dbgsym libpixman-1-0-dbgsym libgexiv2-2-dbgsym libexiv2-28-dbgsym; do \
      apt-get install -y --no-install-recommends "$p" > /tmp/apt.log 2>&1 && echo "installed $p" || { echo "not installed: $p"; tail -2 /tmp/apt.log; }; done \
 && rm -rf /var/lib/apt/lists/*
