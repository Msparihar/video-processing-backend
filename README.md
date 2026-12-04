# Video Processing Backend

![FastAPI](https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white)
![FFmpeg](https://img.shields.io/badge/FFmpeg-007808?logo=ffmpeg&logoColor=white)
![Celery](https://img.shields.io/badge/Celery-37814A?logo=celery&logoColor=white)
![Redis](https://img.shields.io/badge/Redis-DC382D?logo=redis&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-4169E1?logo=postgresql&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Upload a video, queue an FFmpeg edit, and download the result. FastAPI serves the API, Celery runs background trims and overlays, and PostgreSQL links each output to its source video.

![Video Processing Backend Demo](assets/demo.gif)

[Watch full HD demo video (MP4)](assets/demo.mp4)

The demo shows the OpenAPI routes and uses responses from a local trim run. Follow the upload through a Redis-backed task, a PostgreSQL record, and a successful download.

## Architecture

```mermaid
flowchart LR
    Client["HTTP client / Swagger UI"] <-->|"Upload, queue, poll, download"| API[FastAPI]
    API -->|"Queue task and read state"| Redis["Redis broker and result backend"]
    Redis -->|"Deliver task"| Worker[Celery worker]
    Worker -->|"Return task result"| Redis
    API -->|"Run synchronous edits"| FFmpeg
    Worker -->|"Run background edits"| FFmpeg
    API <-->|"Save upload and serve output"| Files["Shared file storage"]
    FFmpeg <-->|"Read source and write output"| Files
    API <-->|"Read and write video records"| DB[(PostgreSQL)]
    Worker -->|"Record processed video"| DB
```

1. Upload a video with `POST /api/v1/upload`. FastAPI saves the file and returns its `id`.
2. Submit that ID to `POST /api/v1/celery/trim` or `POST /api/v1/celery/overlay`. Redis delivers the task to a Celery worker.
3. Poll `GET /api/v1/celery/status/{task_id}`. The worker runs FFmpeg and writes a `processed_videos` row in PostgreSQL.
4. Check for `state: SUCCESS` and `result.status: completed`. Download the output using `result.processed_video_id`.

Celery reports progress through states such as `PENDING` and `SUCCESS`. `SUCCESS` means the worker returned a result. Check `result.status` for the processing outcome.

## Quickstart

### Docker Compose

Install Docker with the Compose plugin. Run these commands in the checkout.

```bash
git clone https://github.com/Msparihar/video-processing-backend.git
cd video-processing-backend
docker compose up --build -d
curl --retry 10 --retry-delay 1 --retry-all-errors -fsS http://localhost:8000/health
```

Open [Swagger UI](http://localhost:8000/docs) to try the API. FastAPI creates the tables when it starts against an empty database. The API and worker share the `uploads/`, `processed/`, and `assets/` directories.

### Local Python

Install Python 3.13, `uv`, FFmpeg with `ffprobe`, and `libmagic`. Use Compose for PostgreSQL and Redis, or point `.env` at existing services.

```bash
docker compose up -d --wait postgres redis
cp .env.example .env
mkdir -p static
uv sync --locked
uv run --env-file .env uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Start the worker in another terminal from the same directory.

```bash
uv run --env-file .env celery -A app.celery_app worker --loglevel=info --concurrency=1 -Q default
```

### Try a trim

1. Open [Swagger UI](http://localhost:8000/docs).
2. Send a short MP4 as the multipart `file` field to `POST /api/v1/upload`. Copy the response `id`.
3. Call `POST /api/v1/celery/trim` with the following shape. Set `end_time` within the uploaded clip.

   ```json
   {
     "video_id": "<upload-response-id>",
     "start_time": 0,
     "end_time": 2
   }
   ```

4. Poll `GET /api/v1/celery/status/{task_id}` using the returned `task_id`.
5. Copy `result.processed_video_id` from the completed result. Use it in `GET /api/v1/processed/{processed_id}/download`.

## API reference

See the [OpenAPI document](http://localhost:8000/openapi.json) for request and response schemas.

| Method | Path | Operation |
| --- | --- | --- |
| `POST` | `/api/v1/upload` | Upload a multipart video and get its `id`. |
| `GET` | `/api/v1/videos` | List uploaded videos. |
| `GET` | `/api/v1/videos/{video_id}` | Read upload metadata. |
| `GET` | `/api/v1/videos/{video_id}/download` | Download the original file. |
| `POST` | `/api/v1/trim` | Trim by start and end time in seconds. |
| `POST` | `/api/v1/overlay` | Add a text, image, or video overlay. |
| `POST` | `/api/v1/watermark` | Add an image watermark with position and opacity. |
| `POST` | `/api/v1/quality` | Transcode to the first resolution in `qualities`. Use `1080p`, `720p`, or `480p`. |
| `POST` | `/api/v1/celery/trim` | Queue a trim and return a `task_id`. |
| `POST` | `/api/v1/celery/overlay` | Queue an overlay and return a `task_id`. |
| `POST` | `/api/v1/celery/echo` | Send a test message through the worker. |
| `GET` | `/api/v1/celery/status/{task_id}` | Read the task state and result. |
| `GET` | `/api/v1/processed/{processed_id}/download` | Download a processed file. |
| `POST` | `/api/v1/videos/{video_id}/prepare-streaming` | Generate HLS variants. Pass `qualities` as query parameters. |
| `GET` | `/api/v1/videos/{video_id}/streaming-info` | Read available streaming variants. |
| `GET` | `/api/v1/videos/{video_id}/master.m3u8` | Serve the HLS master playlist. |
| `GET` | `/api/v1/videos/{video_id}/stream/{quality}.m3u8` | Serve a quality playlist. |
| `GET` | `/api/v1/videos/{video_id}/stream/{quality}_{segment}.ts` | Serve a video segment. |
| `POST` | `/api/v1/videos/{video_id}/speed-variant` | Create a speed-adjusted variant. |
| `GET` | `/api/v1/videos/{video_id}/speed-variant/{variant_id}/download` | Download the speed-adjusted file. |
| `GET` | `/health` | Check FFmpeg and ffprobe. |

For image and video overlays, place the source file in `ASSETS_DIR` and pass its relative path as `content`. For watermarks, use `watermark_path`.

## Configuration

[`.env.example`](.env.example) contains local development values. Load it into the process with `uv run --env-file .env` so Celery can read its broker settings. Compose sets service addresses directly.

| Variable | Local example value | Purpose |
| --- | --- | --- |
| `DATABASE_URL` | `postgresql://postgres:password@127.0.0.1:5432/video_processing` | PostgreSQL connection. |
| `CELERY_BROKER_URL` | `redis://127.0.0.1:6379/0` | Task queue. |
| `CELERY_RESULT_BACKEND` | `redis://127.0.0.1:6379/0` | Task state and results. |
| `CELERY_TASK_QUEUE` | `default` | Queue name. Match the worker's `-Q` argument. |
| `CELERY_TASK_TIME_LIMIT` | `0` | Hard task limit in seconds. `0` disables it. |
| `CELERY_TASK_SOFT_TIME_LIMIT` | `0` | Soft task limit in seconds. `0` disables it. |
| `REDIS_URL` | `redis://127.0.0.1:6379/0` | Redis setting. Celery reads the two `CELERY_*` URLs above. |
| `UPLOAD_DIR` | `uploads` | Source video directory. |
| `PROCESSED_DIR` | `processed` | Synchronous output and streaming directory. Background trims and overlays write to `processed/`. |
| `ASSETS_DIR` | `assets` | Overlay and watermark directory. |
| `FFMPEG_PATH` / `FFPROBE_PATH` | `ffmpeg` / `ffprobe` | Video processing and inspection binaries. |
| `MAX_FILE_SIZE` | `524288000` | Upload size limit in bytes. |
| `ALLOWED_VIDEO_TYPES` | See `.env.example` | JSON array of accepted video MIME types. |
| `SECRET_KEY` | `replace-with-a-local-value` | Reserved setting. The video routes currently have no authentication. |

Use the quickstart in a trusted development environment. The API serves local media without authentication.

## License

[MIT](LICENSE) © 2026 Manish Singh Parihar.
