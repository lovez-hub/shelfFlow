FROM python:3.12-slim AS build
WORKDIR /srv
RUN pip install --no-cache-dir uv==0.13.10
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-install-project --no-cache

FROM python:3.12-slim
WORKDIR /srv
ENV PATH="/srv/.venv/bin:$PATH" PYTHONDONTWRITEBYTECODE=1
COPY --from=build /srv/.venv /srv/.venv
COPY app ./app
USER 65532:65532
EXPOSE 8000
CMD ["uvicorn", "app.api:create_app", "--factory", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
