#!/bin/bash
set -e

source dev-container-features-test-lib

check "R 4.0.0 is available" Rscript -e 'stopifnot(as.character(getRversion()) == "4.0.0")'
check "renv and renvvv are available" Rscript -e 'stopifnot(requireNamespace("renv", quietly = TRUE), requireNamespace("renvvv", quietly = TRUE))'

useradd -m renvtest
mkdir -p /workspaces/renv-compat /home/renvtest/R
chown renvtest:renvtest /workspaces/renv-compat /home/renvtest/R

cat > /tmp/renv-r40-test.sh <<'EOF'
#!/bin/bash
set -e
export R_LIBS_USER=/home/renvtest/R
cd /workspaces/renv-compat
Rscript -e 'remotes::install_version("renv", version = "1.0.0", lib = "/home/renvtest/R", upgrade = "never", repos = "https://cloud.r-project.org")'
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0"); renv::init(bare = TRUE, restart = FALSE)'
lib="$(Rscript --slave -e 'cat(renv::paths$library())')"
case "$lib" in /workspaces/.local/lib/R/library/*) ;; *) echo "Unexpected library: $lib" >&2; exit 1 ;; esac
test ! -e "$lib/jsonlite"
test -z "$(find /renv/cache -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"
cat > renv.lock <<'LOCK'
{
  "R": {"Version": "4.0.0", "Repositories": [{"Name": "CRAN", "URL": "https://cloud.r-project.org"}]},
  "Packages": {
    "renv": {"Package": "renv", "Version": "1.0.0", "Source": "Repository", "Repository": "CRAN"},
    "jsonlite": {"Package": "jsonlite", "Version": "1.8.8", "Source": "Repository", "Repository": "CRAN", "Hash": "e1b9c55281c5adc4dd113652d9e26768"}
  }
}
LOCK
cp renv.lock original.lock
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0"); renv::restore(prompt = FALSE)'
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0", as.character(packageVersion("jsonlite")) == "1.8.8"); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
test -L "$lib/jsonlite"
case "$(readlink -f "$lib/jsonlite")" in /renv/cache/*/jsonlite) ;; *) exit 1 ;; esac
printf 'existing workspace file\n' > _dependencies.R
renv-cache-restore --restore
test "$(cat _dependencies.R)" = "existing workspace file"
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0", as.character(packageVersion("jsonlite")) == "1.8.8")'
test -L "$lib/jsonlite"
rm "$lib/jsonlite"
env RENV_CONFIG_REPOS_OVERRIDE=file:///nonexistent-renv-test-repository \
    http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
    HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
    ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= \
    Rscript -e 'renv::restore(prompt = FALSE); stopifnot(as.character(packageVersion("jsonlite")) == "1.8.8"); library(jsonlite)'
test -L "$lib/jsonlite"
case "$(readlink -f "$lib/jsonlite")" in /renv/cache/*/jsonlite) ;; *) exit 1 ;; esac
cmp -s renv.lock original.lock
EOF
check "non-root pinned renv restore and offline cache reuse" su -s /bin/bash renvtest -c 'bash /tmp/renv-r40-test.sh'

reportResults
