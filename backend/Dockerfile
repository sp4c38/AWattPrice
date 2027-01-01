FROM python:3.11-slim

WORKDIR /usr/src/awattprice

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
ENV PATH="/usr/src/awattprice/.venv/bin:$PATH"

# LightGBM needs OpenMP.
RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir "uv>=0.11.1,<0.12.0"

COPY pyproject.toml uv.lock README.md ./

RUN uv sync --locked --no-dev --extra forecast --no-install-project

COPY src ./src

RUN uv sync --locked --no-dev --extra forecast --no-editable

CMD ["gunicorn", "--workers", "1", "--access-logfile", "-", "--access-logformat", "%(t)s %(h)s - \"%(r)s\" %(s)s", "--bind", "unix:/etc/awattprice/socket/awattprice.sock", "-k", "uvicorn.workers.UvicornWorker", "awattprice.api:app"]
