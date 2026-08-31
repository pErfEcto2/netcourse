#!/usr/bin/env bash
# Only the container plumbing. The zone data and the views are the exercise.
source "${NC_LIB:?}"

# named drops CAP_DAC_OVERRIDE at startup, so root inside the container cannot
# write a directory owned by the host user. Open it up before named needs it.
chmod 0777 "${LAB_DIR}"

cat > "${LAB_DIR}/named.conf" <<'EOF'
options {
    directory "/lab";
    pid-file "/lab/named.pid";
    listen-on { any; };
    listen-on-v6 { none; };
    dnssec-validation no;
};
controls { };

// Your views go here. Once any zone is inside a view, every zone must be.
EOF
chmod 0666 "${LAB_DIR}/named.conf"
exit 0
