from pathlib import Path
from fastapi import FastAPI
from fastapi.openapi.docs import get_swagger_ui_html
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from app.api import radar

app = FastAPI(
    title="校園二手商品情報雷達 API",
    docs_url=None,
    openapi_url="/api/openapi.json",
)

BASE_DIR = Path(__file__).resolve().parent.parent
PUBLIC_DIR = BASE_DIR / "webui"

if PUBLIC_DIR.exists():
  app.mount("/static", StaticFiles(directory=str(PUBLIC_DIR)), name="static")


@app.get("/")
async def serve_index():
  return FileResponse(PUBLIC_DIR / "index.html")


@app.get("/api/health")
def health_check():
  return {"status": "ok", "project": "Campus Secondhand Radar"}


@app.get("/api/docs", include_in_schema=False)
def swagger_ui():
  return get_swagger_ui_html(
      openapi_url="openapi.json",
      title=app.title + " - Swagger UI",
  )


# 掛載期末專題路由
app.include_router(radar.router)