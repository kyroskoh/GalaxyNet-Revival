# Runs smoke_test.py inside the galaxynet docker network
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends python3 \
    && rm -rf /var/lib/apt/lists/*
COPY *.py /test/
ENTRYPOINT ["python3", "/test/smoke_test.py"]
