#!/usr/bin/env bash
# Generic dev.sh - Vosk (std). Mengikut corak dev.sh CG generik.
# Usage: ./scripts/dev.sh install | status | selftest
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVICE_NAME="${SERVICE_NAME:-vosk-std}"
IMAGE_NAME="${IMAGE_NAME:-vosk:std}"
CONTAINER_NAME="${CONTAINER_NAME:-vosk-std}"
SERVICE_PORT="${SERVICE_PORT:-9132}"
APP_PORT="${APP_PORT:-9132}"
CG_URL="${CG_URL:-http://127.0.0.1:8440}"
CG_HEALTH_URL="${CG_URL}/api/health"
CG_CONFIG_URL="${CG_URL}/api/config"
HEALTH_URL="http://127.0.0.1:${SERVICE_PORT}/health"
BUILD_WHEELS_DIR="${ROOT}/.cg-build-wheels"
CG_POOL_DIR_DEFAULT="/opt/04-my-apps/cg-cache/pool"
MODEL_DIR="${MODEL_DIR:-/opt/03-ai-heavy/vosk/models}"
MODEL_NAME="${MODEL_NAME:-vosk-model-small-en-us-0.15}"
trap 'cleanup_wheels' EXIT
DC_CENTRAL="${DC_CENTRAL:-${ROOT}/../../docker-compose.yml}"
OLD_IMAGE_ID=""
log() { echo "[dev.sh] $*"; }
warn() { echo "[dev.sh][WARN] $*" >&2; }
die() { echo "[dev.sh][ERROR] $*" >&2; exit 1; }

detect_dockerfile() {
  if [ ! -f "${ROOT}/Dockerfile" ]; then die "Dockerfile not found at ${ROOT}/Dockerfile"; fi
  log "Dockerfile OK: ${ROOT}/Dockerfile"
}
detect_service() {
  log "Service: ${SERVICE_NAME} image=${IMAGE_NAME} container=${CONTAINER_NAME} port=${SERVICE_PORT}"
}
detect_health() {
  log "Health endpoint: ${HEALTH_URL}"
}
CG_AVAILABLE=0
CG_STATUS="FAIL"
detect_cg() {
  log "Detect CG: asking ${CG_HEALTH_URL} ..."
  if curl -sf --max-time 5 "${CG_HEALTH_URL}" >/dev/null 2>&1; then
    CG_AVAILABLE=1
    CG_STATUS="OK"
    log "CG status OK - CG is active, alive, usable. Using CG."
  else
    CG_AVAILABLE=0
    CG_STATUS="FAIL"
    warn "CG status FAIL / not up yet - bypass, fly internet first (bootstrap)."
  fi
  log "CG_AVAILABLE=${CG_AVAILABLE} CG_STATUS=${CG_STATUS}"
}
fetch_cg_config() {
  if [ "${CG_AVAILABLE}" = "1" ]; then
    log "Fetch CG config: ${CG_CONFIG_URL}"
    if curl -sf --max-time 5 "${CG_CONFIG_URL}" -o /tmp/cg-config.json 2>/dev/null; then
      log "CG config OK: /tmp/cg-config.json"
      head -c 500 /tmp/cg-config.json; echo ""
    else
      warn "CG config read failed, continuing with defaults. CG is still OK for wheels."
    fi
  else
    log "Bypass: CG not up, skipping fetch_cg_config."
  fi
}
check_blocked() {
  if docker ps --format "{{.Names}} {{.Ports}}" 2>/dev/null | grep -q "${SERVICE_PORT}"; then
    warn "Port ${SERVICE_PORT} already in use. Check docker ps."
  fi
}
resolve_pool_dir() {
  if [ -n "${CG_POOL_DIR:-}" ] && [ -d "${CG_POOL_DIR}" ]; then
    echo "${CG_POOL_DIR}"
    return 0
  fi
  if [ -d "${CG_POOL_DIR_DEFAULT}" ]; then
    echo "${CG_POOL_DIR_DEFAULT}"
    return 0
  fi
  return 1
}
cleanup_wheels() {
  mkdir -p "${BUILD_WHEELS_DIR}"
  rm -f "${BUILD_WHEELS_DIR}"/*.whl "${BUILD_WHEELS_DIR}"/*.tar.gz "${BUILD_WHEELS_DIR}"/*.pieces "${BUILD_WHEELS_DIR}"/.keep 2>/dev/null || true
  touch "${BUILD_WHEELS_DIR}/.gitkeep"
  log "Cleanup: wheels removed, .gitkeep kept, folder kept."
}
cleanup_pycache() {
  log "Cleanup pycache: deleting __pycache__ / *.pyc / *.pyo under ${ROOT}"
  find "${ROOT}" -type d -name "__pycache__" -prune -exec rm -rf {} + 2>/dev/null || true
  find "${ROOT}" -type f \( -name "*.pyc" -o -name "*.pyo" \) -delete 2>/dev/null || true
  log "Cleanup pycache: done."
}
collect_specs() {
  log "Collect specs: CG_AVAILABLE=${CG_AVAILABLE}"
  cleanup_pycache
  mkdir -p "${BUILD_WHEELS_DIR}"
  rm -f "${BUILD_WHEELS_DIR}"/*.whl "${BUILD_WHEELS_DIR}"/*.tar.gz "${BUILD_WHEELS_DIR}"/*.pieces "${BUILD_WHEELS_DIR}"/.keep 2>/dev/null || true
  if [ "${CG_AVAILABLE}" != "1" ]; then
    log "Bypass path: no wheel sent. Dockerfile will install from internet."
    touch "${BUILD_WHEELS_DIR}/.gitkeep"
    return 0
  fi
  POOL_DIR="$(resolve_pool_dir || true)"
  log "Pool dir: ${POOL_DIR}"
  PY_TAG="$(grep -E '^FROM python:' "${ROOT}/Dockerfile" 2>/dev/null | head -1 | sed -E 's/.*python:([0-9]+\.[0-9]+).*/\1/')"
  if [ -z "${PY_TAG}" ]; then PY_TAG="3.12"; fi
  PY_NODOT="$(echo "${PY_TAG}" | tr -d '.')"
  log "Docker python: ${PY_TAG} (cp${PY_NODOT})"
  python3 - "$POOL_DIR" "${BUILD_WHEELS_DIR}" "${ROOT}/requirements.txt" "python:${PY_TAG}-slim" "${PY_NODOT}" << 'PYIN'
import sys, subprocess, shutil, re
from pathlib import Path
pool_dir = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
req_file = Path(sys.argv[3])
docker_img = sys.argv[4]
py_nodot = sys.argv[5]
def norm(s): return re.sub(r"[-_.]+", "-", s).lower()
def log(s): print(f"[dev.sh] {s}")
def warn(s): print(f"[dev.sh][WARN] {s}")
copied = 0
reqs = []
if req_file.exists():
    for line in req_file.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^([A-Za-z0-9_.-]+)\s*(==|>=|<=|~=|!=|>|<)?\s*([^\s;]+)?", line)
        if m:
            reqs.append((m.group(1), m.group(2) or "", m.group(3) or ""))
else:
    reqs = []
for name, op, want in reqs:
    found = None
    cands = sorted(pool_dir.glob("*.whl"), key=lambda x: x.stat().st_mtime, reverse=True)
    for c in cands:
        if ".pieces" in c.name:
            continue
        parts = c.name.split("-")
        if len(parts) < 2:
            continue
        if norm(parts[0]) != norm(name):
            continue
        ver = parts[1]
        ok = True
        if op == "==" and ver != want: ok = False
        if op == ">=" and ver < want: ok = False
        if op == "<=" and ver > want: ok = False
        if op == "!=" and ver == want: ok = False
        if ok:
            found = c
            break
    if found:
        shutil.copyfile(found, out_dir / found.name)
        copied += 1
        log(f"CG OK: {name}{op}{want} -> {found.name}")
    else:
        spec = f"{name}{op}{want}" if op else name
        td = out_dir / "trans_tmp"
        td.mkdir(exist_ok=True)
        rt = subprocess.run(["docker", "run", "--rm", "-v", f"{out_dir}:/out", docker_img, "pip", "download", "-d", "/out/trans_tmp", spec], capture_output=True, text=True)
        if rt.returncode != 0:
            warn(f"Direct fetch fail for {spec}: {rt.stderr[-500:]}")
        else:
            for f in list(td.glob("*.whl")) + list(td.glob("*.tar.gz")):
                shutil.copyfile(f, out_dir / f.name)
                try: shutil.copyfile(f, pool_dir / f.name)
                except Exception: pass
                copied += 1
                log(f"CG FETCH OK: {f.name}")
        for q in td.glob("*"):
            if q.is_file(): q.unlink()
        try: td.rmdir()
        except Exception: pass
for name, op, want in reqs:
    spec = f"{name}{op}{want}" if op else name
    td = out_dir / "trans_tmp"
    td.mkdir(exist_ok=True)
    rt = subprocess.run(["docker", "run", "--rm", "-v", f"{out_dir}:/out", docker_img, "pip", "download", "-d", "/out/trans_tmp", spec], capture_output=True, text=True)
    if rt.returncode != 0:
        warn(f"Transitive fetch fail for {spec}")
        for q in td.glob("*"):
            if q.is_file(): q.unlink()
        try: td.rmdir()
        except Exception: pass
        continue
    have = {norm(f.name.split("-")[0]) for f in out_dir.glob("*") if f.suffix in (".whl", ".gz")}
    for f in list(td.glob("*.whl")) + list(td.glob("*.tar.gz")):
        n = norm(f.name.split("-")[0])
        if n not in have:
            shutil.copyfile(f, out_dir / f.name)
            try: shutil.copyfile(f, pool_dir / f.name)
            except Exception: pass
            copied += 1
            log(f"CG TRANSITIVE OK: {f.name}")
            have.add(n)
    for q in td.glob("*"):
        if q.is_file(): q.unlink()
    try: td.rmdir()
    except Exception: pass
for bd in ["setuptools", "wheel"]:
    td = out_dir / "trans_tmp"
    td.mkdir(exist_ok=True)
    rt = subprocess.run(["docker", "run", "--rm", "-v", f"{out_dir}:/out", docker_img, "pip", "download", "-d", "/out/trans_tmp", bd], capture_output=True, text=True)
    if rt.returncode == 0:
        have = {norm(f.name.split("-")[0]) for f in out_dir.glob("*") if f.suffix in (".whl", ".gz")}
        for f in list(td.glob("*.whl")) + list(td.glob("*.tar.gz")):
            if norm(f.name.split("-")[0]) not in have:
                shutil.copyfile(f, out_dir / f.name)
                try: shutil.copyfile(f, pool_dir / f.name)
                except Exception: pass
                copied += 1
                log(f"CG BUILD DEP OK: {f.name}")
    for q in td.glob("*"):
        if q.is_file(): q.unlink()
    try: td.rmdir()
    except Exception: pass
print(f"[dev.sh] Wheels copied from pool + fetch: {copied}")
PYIN
  ls -l "${BUILD_WHEELS_DIR}/" || true
  if [ -z "$(ls -A "${BUILD_WHEELS_DIR}/" 2>/dev/null | grep -v .gitkeep)" ]; then
    warn "Wheel dir empty - DOWNGRADE CG_AVAILABLE=1 -> 0. This trip becomes bootstrap."
    CG_AVAILABLE=0
    CG_STATUS="DOWNGRADED-BOOTSTRAP"
    log "CG_AVAILABLE=${CG_AVAILABLE} CG_STATUS=${CG_STATUS}"
    touch "${BUILD_WHEELS_DIR}/.gitkeep"
  fi
}
cg_fetch_and_wait() {
  if [ "${CG_AVAILABLE}" = "1" ]; then
    log "cg_fetch_and_wait: wheel dir ready, continuing to build."
  fi
}
capture_old_image() {
  OLD_IMAGE_ID="$(docker images --format "{{.ID}} {{.Repository}}:{{.Tag}}" 2>/dev/null | grep -F "${IMAGE_NAME}" | head -1 | cut -d " " -f 1 || true)"
  if [ -n "${OLD_IMAGE_ID}" ]; then
    log "Old image captured: ${IMAGE_NAME} ID=${OLD_IMAGE_ID}"
  else
    log "Old image: none for ${IMAGE_NAME}, first build."
  fi
}
do_build() {
  log "Build: docker buildx build --build-arg CG_AVAILABLE=${CG_AVAILABLE} -t ${IMAGE_NAME} ${ROOT}"
  (cd "${ROOT}" && docker buildx build --build-arg CG_AVAILABLE="${CG_AVAILABLE}" -t "${IMAGE_NAME}" .)
  log "Build OK: ${IMAGE_NAME}"
}
do_prune() {
  log "Prune: stopping old container ${CONTAINER_NAME} if present."
  docker stop "${CONTAINER_NAME}" 2>/dev/null || true
  docker rm "${CONTAINER_NAME}" 2>/dev/null || true
  NEW_IMAGE_ID="$(docker images --format "{{.ID}} {{.Repository}}:{{.Tag}}" 2>/dev/null | grep -F "${IMAGE_NAME}" | head -1 | cut -d " " -f 1 || true)"
  if [ -n "${OLD_IMAGE_ID}" ] && [ -n "${NEW_IMAGE_ID}" ] && [ "${OLD_IMAGE_ID}" != "${NEW_IMAGE_ID}" ]; then
    log "Prune: removing old image ID=${OLD_IMAGE_ID} (new ID=${NEW_IMAGE_ID})"
    docker rmi "${OLD_IMAGE_ID}" 2>/dev/null || true
  else
    log "Prune: old image ID same as new or none, skipping explicit rmi."
  fi
  log "Prune: removing dangling images."
  docker image prune -f 2>/dev/null || true
  log "Prune: removing build cache."
  docker builder prune -f 2>/dev/null || true
  log "Prune: done."
}
do_port_mapping() {
  log "Port mapping: ${SERVICE_PORT} -> ${CONTAINER_NAME} (DC central ${DC_CENTRAL})"
  log "dev.sh does NOT edit DC central. Edit DC central yourself. Snippet:"
  echo "  ${SERVICE_NAME}:"
  echo "    image: ${IMAGE_NAME}"
  echo "    container_name: ${CONTAINER_NAME}"
  echo "    ports: [\"${SERVICE_PORT}:${APP_PORT}\"]"
  echo "    volumes: [\"${MODEL_DIR}:/models:ro\"]"
  log "Run: (cd ${ROOT}/../.. && docker compose up -d ${SERVICE_NAME})"
}
do_start() {
  if [ -f "${DC_CENTRAL}" ] && grep -q "^  ${SERVICE_NAME}:" "${DC_CENTRAL}"; then
    log "Start via DC central: docker compose up -d ${SERVICE_NAME}"
    if (cd "${ROOT}/../.." && docker compose up -d "${SERVICE_NAME}"); then
      log "Start OK via DC central."
      return 0
    fi
    warn "DC central start failed, fallback to docker run."
  else
    log "DC central has no ${SERVICE_NAME} service, starting via docker run."
  fi
  log "Start via docker run fallback: port ${SERVICE_PORT} on 0.0.0.0 for LAN."
  docker run -d --name "${CONTAINER_NAME}" --restart unless-stopped \
    --network ai-network \
    -p ${SERVICE_PORT}:${APP_PORT} \
    -e PORT=${APP_PORT} -e HOST=0.0.0.0 -e PYTHONUNBUFFERED=1 \
    -e VOSK_MODEL_PATH="/models/${MODEL_NAME}" \
    -v "${MODEL_DIR}:/models:ro" \
    "${IMAGE_NAME}"
}
do_selftest() {
  log "Selftest: waiting for service to answer ${HEALTH_URL} ..."
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if curl -sf --max-time 3 "${HEALTH_URL}" >/dev/null 2>&1; then
      log "Selftest OK: service answered on attempt ${i}."
      return 0
    fi
    sleep 2
  done
  warn "Selftest FAIL: service did not answer after 30s."
  return 1
}
do_status() {
  log "Status:"
  docker ps --filter "name=${CONTAINER_NAME}" --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' || true
  curl -s --max-time 5 "${HEALTH_URL}" | head -c 500; echo ""
}
cmd="${1:-install}"
case "${cmd}" in
  install)
    detect_dockerfile
    detect_service
    detect_health
    detect_cg
    fetch_cg_config
    check_blocked
    collect_specs
    cg_fetch_and_wait
    capture_old_image
    do_build
    cleanup_wheels
    do_prune
    do_port_mapping
    do_start
    do_selftest || true
    do_status
    ;;
  status)
    do_status
    ;;
  selftest)
    do_selftest
    ;;
  *)
    echo "Usage: $0 install | status | selftest"
    exit 1
    ;;
esac
