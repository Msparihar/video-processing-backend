FROM python:3.13

# Install system dependencies including FFmpeg
RUN apt-get update && apt-get install -y \
	ffmpeg \
	libmagic1 \
	fonts-noto \
	&& rm -rf /var/lib/apt/lists/*

# Install uv
RUN pip install uv

WORKDIR /app

COPY . .

# FastAPI checks for the static directory at startup.
RUN uv sync --locked && mkdir -p static

EXPOSE 8000

CMD ["uv", "run", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
