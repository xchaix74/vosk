# vosk-std - CG-compatible
# Build ONLY via: ./scripts/dev.sh install
FROM python:3.12-slim

ARG CG_AVAILABLE=0
ARG CG_VERSION=3.0.0
ENV CG_VERSION=$CG_VERSION
ENV PYTHONUNBUFFERED=1
ENV PYTHONDONTWRITEBYTECODE=1
ENV PORT=9132
ENV VOSK_MODEL_PATH=/models/vosk-model-small-en-us-0.15

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
        libsndfile1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt /app/requirements.txt
COPY server.py /app/server.py
COPY .cg-build-wheels/ /tmp/cg-wheels/

RUN if [ "$CG_AVAILABLE" = "1" ]; then \
      echo "CG build: CG OK, install from CG wheels in /tmp/cg-wheels"; \
      ls -l /tmp/cg-wheels/; \
      pip install --no-index --find-links=/tmp/cg-wheels -r /app/requirements.txt; \
    else \
      echo "CG build: CG not up, install from internet (bootstrap)"; \
      pip install --no-cache-dir -r /app/requirements.txt; \
    fi

EXPOSE 9132
CMD ["python", "-u", "server.py"]
