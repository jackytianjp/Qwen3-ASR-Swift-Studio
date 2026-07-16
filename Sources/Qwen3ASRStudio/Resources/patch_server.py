"""Expose mlx-qwen3-asr's native chunk progress through the async job API."""
from pathlib import Path
import mlx_qwen3_asr.server as server

p = Path(server.__file__)
s = p.read_text()
changes = [
    ("    error: Optional[str] = None\n    temp_path:", "    error: Optional[str] = None\n    progress: float = 0.0\n    temp_path:"),
    ("                return_chunks=True,\n            )", "                return_chunks=True,\n                on_progress=lambda event: setattr(job, 'progress', float(event.get('progress', job.progress))),\n            )"),
    ('            "created_at": _format_time(job.created_at),\n        }\n\n        if job.status == JobStatus.COMPLETED:', '            "created_at": _format_time(job.created_at),\n            "progress": 1.0 if job.status == JobStatus.COMPLETED else job.progress,\n        }\n\n        if job.status == JobStatus.COMPLETED:'),
]
for old, new in changes:
    if new not in s:
        if old not in s:
            raise SystemExit(f"Cannot patch server; expected fragment missing: {old[:60]!r}")
        s = s.replace(old, new, 1)

marker = "# QWEN_STUDIO_STREAMING_API"
if marker not in s:
    anchor = "    return app\n"
    extension = r'''
    # QWEN_STUDIO_STREAMING_API
    stream_states = {}

    @app.post("/stream/start")
    async def studio_stream_start(request: Request) -> dict:
        _check_auth(request)
        payload = await request.json()
        stream_id = f"s_{uuid.uuid4().hex}"
        stream_states[stream_id] = state.session.init_streaming(
            context=payload.get("context", ""),
            language=payload.get("language") or None,
            chunk_size_sec=4.0,
            max_context_sec=60.0,
            unfixed_chunk_num=2,
            unfixed_token_num=8,
            finalization_mode="accuracy",
            endpointing_mode="energy",
            endpoint_lookback_sec=0.5,
            endpoint_min_chunk_sec=1.0,
        )
        return {"stream_id": stream_id, "text": ""}

    @app.post("/stream/{stream_id}/feed")
    async def studio_stream_feed(request: Request, stream_id: str) -> dict:
        _check_auth(request)
        stream_state = stream_states.get(stream_id)
        if stream_state is None:
            raise HTTPException(status_code=404, detail="Stream not found")
        import numpy as np
        raw = await request.body()
        pcm = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
        async with state.inference_lock:
            stream_state = await asyncio.to_thread(state.session.feed_audio, pcm, stream_state)
        stream_states[stream_id] = stream_state
        return {"text": stream_state.text, "stable_text": stream_state.stable_text, "language": stream_state.language}

    @app.post("/stream/{stream_id}/finish")
    async def studio_stream_finish(request: Request, stream_id: str) -> dict:
        _check_auth(request)
        stream_state = stream_states.pop(stream_id, None)
        if stream_state is None:
            raise HTTPException(status_code=404, detail="Stream not found")
        async with state.inference_lock:
            stream_state = await asyncio.to_thread(state.session.finish_streaming, stream_state)
        return {"text": stream_state.text, "stable_text": stream_state.stable_text, "language": stream_state.language}

'''
    if anchor not in s:
        raise SystemExit("Cannot patch streaming API: return app anchor missing")
    s = s.replace(anchor, extension + anchor, 1)
# Upgrade settings in an already-patched runtime without rebuilding the venv.
s = s.replace("            chunk_size_sec=2.0,\n            max_context_sec=30.0,\n            finalization_mode=\"latency\",\n            endpointing_mode=\"energy\",", "            chunk_size_sec=4.0,\n            max_context_sec=60.0,\n            unfixed_chunk_num=2,\n            unfixed_token_num=8,\n            finalization_mode=\"accuracy\",\n            endpointing_mode=\"energy\",\n            endpoint_lookback_sec=0.5,\n            endpoint_min_chunk_sec=1.0,")
p.write_text(s)
