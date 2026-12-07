# 📡 校園二手商品情報雷達 (Campus Secondhand Radar)

整合分散於校園社群（Dcard 校版、Dcard 二手板、FB 拍賣社團）的二手交易貼文，提供跨平台關鍵字搜尋、預算篩選、個人降價目標追蹤，以及社群聯防自動下架機制的資料庫應用系統。

## 🛠️ 系統技術架構

* **後端框架**：Python 3 / FastAPI / Uvicorn
* **資料庫系統**：PostgreSQL（採用 `radar_eer` 物件繼承 EER 模型與 `public` 視圖封裝）
* **前端介面**：HTML5 / Tailwind CSS / Vanilla JavaScript（SPA 單頁式互動與相對路徑 API 呼叫）

## 🗄️ 資料庫設計亮點 (EER & 最小權限原則)

1. **物件繼承架構 (`radar_eer`)**：
   * 頂層通用實體 `object` 統一管理識別碼 (`oid`)、標題與建立時間。
   * 子實體 `user`、`source`、`post`、`item` 透過主鍵兼外鍵繼承 `object`。
   * 通用關聯表 `orel` 透過 `rel_type` 支援多維度行為（`publishes` 來源發布、`contains` 貼文包含商品、`favorite` 收藏降價、`report` 社群檢舉）。
2. **視圖封裝與權限隔離**：
   * API 專用帳號 `dev_user` 僅被授權查詢 `public.radar_subclass`、`public.radar_itemlist`、`public.radar_favorites` 與 `public.radar_reports` 四個視圖。
   * 寫入權限嚴格限制於 `orel` 互動紀錄與 `item(status)` 欄位級別更新，落實最小權限原則。

## 🚀 本地端啟動指南

### 1. 還原 Python 虛擬環境
```powershell
py -m venv venv
.\venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

### 2. 設定環境變數
複製 `.env.example` 並重新命名為 `.env`，填入實際的 PostgreSQL 連線字串：
```env
DATABASE_URL=postgresql://dev_user:your_password@localhost:5432/fastapi_dev
```

### 3. 初始化資料庫（依序於 psql 執行）
```sql
\i 'psql/radar/radar_schema.sql'
\i 'psql/radar/radar_vdata.sql'
\i 'psql/radar/radar_views.sql'
\i 'psql/radar/radar_favorites.sql'
\i 'psql/radar/radar_reports.sql'
```

### 4. 啟動伺服器
雙擊執行 `run.bat`，或於終端機執行：
```powershell
uvicorn app.main:app --host 0.0.0.0 --port 7777 --reload
```
* 網頁介面：`[http://127.0.0.1:7777/](http://127.0.0.1:7777/)`
* Swagger API 文件：`[http://127.0.0.1:7777/api/docs](http://127.0.0.1:7777/api/docs)`

## 📡 核心 API 端點一覽

| 方法 | 路徑 | 功能說明 |
| :--- | :--- | :--- |
| `GET` | `/api/radar/categories` | 取得五大校園二手分類與商品即時數量 |
| `GET` | `/api/radar/items` | 支援關鍵字、分類、價格區間與排序的多條件搜尋 |
| `GET` | `/api/radar/items/{item_oid}` | 查詢單一商品詳情、原文摘要與收藏/檢舉統計 |
| `POST` | `/api/radar/favorites` | 新增商品收藏並設定期望降價目標金額 |
| `GET` | `/api/radar/favorites/{student_id}` | 查詢個人追蹤清單與即時降價達標狀態 |
| `DELETE` | `/api/radar/favorites` | 取消追蹤指定商品 |
| `POST` | `/api/radar/reports` | 提交已售出或違規檢舉（達門檻自動隱藏下架） |
| `GET` | `/api/radar/reports` | 檢視社群聯防回報紀錄 |
| `PATCH` | `/api/radar/items/{item_oid}/restore` | 重置檢舉紀錄並將商品恢復為未售出狀態 |