import os, shutil, subprocess, threading, time, uuid
from pathlib import Path
from fastapi import FastAPI, UploadFile, File, Form, Header, HTTPException
from fastapi.responses import FileResponse
from magic_hour import Client

client = Client(token=os.environ["MAGIC_HOUR_API_KEY"])
APP_TOKEN = os.environ["APP_TOKEN"]
ROOT = Path("jobs")
ROOT.mkdir(exist_ok=True)
jobs = {}
app = FastAPI()

def auth(token):
    if token != APP_TOKEN:
        raise HTTPException(401)

def save(upload, path, max_mb):
    data = upload.file.read(max_mb * 1024 * 1024 + 1)
    if len(data) > max_mb * 1024 * 1024:
        raise HTTPException(413)
    path.write_bytes(data)

def process(job_id, folder, video, face, seconds):
    try:
        res = client.v1.face_swap.generate(
            assets={"face_swap_mode": "all-faces", "video_source": "file",
                    "image_file_path": str(face), "video_file_path": str(video)},
            start_seconds=0.0, end_seconds=seconds,
            wait_for_completion=True, download_outputs=True,
            download_directory=str(folder / "out"))
        if res.status != "complete":
            raise RuntimeError(res.status)
        # علامة مائية دائمة
        subprocess.run(["ffmpeg", "-y", "-i", res.downloaded_paths[0], "-vf",
            "drawtext=text='AI-modified':fontcolor=white:fontsize=h/22:"
            "box=1:boxcolor=black@0.5:x=20:y=h-th-20",
            "-c:a", "copy", str(folder / "result.mp4")], check=True)
        shutil.rmtree(folder / "out")
        jobs[job_id] = "done"
    except Exception as e:
        print("job failed:", e)
        jobs[job_id] = "error"
    finally:
        video.unlink(missing_ok=True)
        face.unlink(missing_ok=True)

@app.post("/jobs")
def create(video: UploadFile = File(), face: UploadFile = File(),
           consent: str = Form(), seconds: float = Form(),
           x_app_token: str = Header("")):
    auth(x_app_token)
    if consent != "true" or not 0 < seconds <= 30:
        raise HTTPException(400)
    job_id = uuid.uuid4().hex
    folder = ROOT / job_id
    folder.mkdir()
    v, f = folder / "input.mp4", folder / "face.jpg"
    save(video, v, 100)
    save(face, f, 10)
    jobs[job_id] = "processing"
    threading.Thread(target=process, args=(job_id, folder, v, f, seconds)).start()
    return {"id": job_id}

@app.get("/jobs/{job_id}")
def status(job_id: str, x_app_token: str = Header("")):
    auth(x_app_token)
    if job_id not in jobs:
        raise HTTPException(404)
    return {"status": jobs[job_id]}

@app.get("/results/{job_id}")
def result(job_id: str, x_app_token: str = Header(""), token: str = ""):
    auth(x_app_token or token)
    if jobs.get(job_id) != "done":
        raise HTTPException(404)
    return FileResponse(ROOT / job_id / "result.mp4", media_type="video/mp4",
                        filename="faceswap.mp4")

def cleanup():
    while True:
        for folder in ROOT.iterdir():
            if time.time() - folder.stat().st_mtime > 86400:
                shutil.rmtree(folder, ignore_errors=True)
                jobs.pop(folder.name, None)
        time.sleep(3600)

threading.Thread(target=cleanup, daemon=True).start()