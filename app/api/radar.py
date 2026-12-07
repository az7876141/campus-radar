from datetime import datetime, timezone
import os
from typing import Optional
from dotenv import load_dotenv
from fastapi import APIRouter, HTTPException, Query
import psycopg
from psycopg.rows import dict_row
from pydantic import BaseModel, Field

load_dotenv()
DATABASE_URL = os.getenv("DATABASE_URL")

router = APIRouter(prefix="/api/radar", tags=["Campus Secondhand Radar"])

# 社群聯防自動隱藏門檻（累積幾位不同學生回報即自動下架，Demo 設為 2 位最方便展示）
AUTO_HIDE_THRESHOLD = 2


# ==========================================
# Pydantic Schemas (輸入格式驗證與防呆)
# ==========================================
class FavoriteCreate(BaseModel):
  student_id: str = Field(..., example="s115321520", description="學生學號")
  item_oid: int = Field(..., gt=0, example=6, description="商品物件編號 (oid)")
  target_price: Optional[float] = Field(
      None, ge=0, example=400, description="期望降價目標金額（選填）"
  )


class ReportCreate(BaseModel):
  student_id: str = Field(..., example="s115321520", description="回報人學號")
  item_oid: int = Field(..., gt=0, example=6, description="商品物件編號 (oid)")
  report_type: str = Field(
      ...,
      example="sold",
      description="回報類型：sold (已售出)、scam (疑似詐騙)、invalid (資訊不實)",
  )
  detail: Optional[str] = Field(
      "",
      max_length=200,
      example="原貼文留言已標記售出",
      description="補充說明（選填）",
  )


# ==========================================
# 1. 分類與商品搜尋 API
# ==========================================
@router.get("/categories")
def get_radar_categories():
  """取得校園二手分類目錄與各分類商品數量"""
  sql = """
        SELECT cid, name, n
        FROM public.radar_subclass
        WHERE pcid = 0
        ORDER BY cid ASC;
    """
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(sql)
        return {"status": "success", "data": cur.fetchall()}
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"分類查詢失敗: {str(e)}")


@router.get("/items")
def search_radar_items(
    q: Optional[str] = Query(None, description="搜尋關鍵字（例如：微積分、機車）"),
    cid: Optional[int] = Query(None, description="分類編號篩選（1~5）"),
    min_price: Optional[float] = Query(None, ge=0, description="最低價格"),
    max_price: Optional[float] = Query(None, ge=0, description="最高價格"),
    sort: str = Query(
        "price_asc",
        description="排序：price_asc (低到高)、price_desc (高到低)、newest (最新)",
    ),
    limit: int = Query(20, ge=1, le=100, description="每頁筆數"),
    offset: int = Query(0, ge=0, description="跳過筆數"),
):
  """多條件搜尋、分類過濾、價格區間篩選與比價排序 API（僅顯示 status='active' 的有效商品）"""
  conditions = ["status = 'active'"]
  params = []

  if q:
    conditions.append("(item_title ILIKE %s OR raw_content ILIKE %s)")
    keyword = f"%{q.strip()}%"
    params.extend([keyword, keyword])

  if cid is not None and cid != 0:
    conditions.append("class_cid = %s")
    params.append(cid)

  if min_price is not None:
    conditions.append("price >= %s")
    params.append(min_price)

  if max_price is not None:
    conditions.append("price <= %s")
    params.append(max_price)

  where_clause = " WHERE " + " AND ".join(conditions)

  order_map = {
      "price_asc": "price ASC NULLS LAST, post_time DESC",
      "price_desc": "price DESC NULLS LAST, post_time DESC",
      "newest": "post_time DESC NULLS LAST",
  }
  order_clause = f" ORDER BY {order_map.get(sort, 'price ASC NULLS LAST')}"

  sql = f"""
        SELECT
            item_oid, item_title, price, status,
            class_cid, class_name, source_platform,
            post_url, raw_content, post_time
        FROM public.radar_itemlist
        {where_clause}
        {order_clause}
        LIMIT %s OFFSET %s;
    """
  params.extend([limit, offset])

  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(sql, tuple(params))
        items = cur.fetchall()
        return {"status": "success", "count": len(items), "data": items}
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"商品搜尋失敗: {str(e)}")


# ==========================================
# 2. 單一商品詳情 API
# ==========================================
@router.get("/items/{item_oid}")
def get_radar_item_detail(item_oid: int):
  """取得單一二手商品完整資訊、原文內容與收藏/檢舉統計"""
  sql_item = """
        SELECT
            item_oid, item_title, price, status,
            class_cid, class_name, source_platform,
            post_url, raw_content, post_time
        FROM public.radar_itemlist
        WHERE item_oid = %s;
    """
  sql_counts = """
        SELECT
            COUNT(*) FILTER (WHERE rel_type = 'favorite') AS favorite_count,
            COUNT(*) FILTER (WHERE rel_type = 'report') AS report_count
        FROM radar_eer.orel
        WHERE oid2 = %s;
    """
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(sql_item, (item_oid,))
        item = cur.fetchone()
        if not item:
          raise HTTPException(
              status_code=404, detail=f"找不到編號為 {item_oid} 的商品"
          )

        cur.execute(sql_counts, (item_oid,))
        counts = cur.fetchone()
        item["favorite_count"] = counts["favorite_count"] if counts else 0
        item["report_count"] = counts["report_count"] if counts else 0

        return {"status": "success", "data": item}
  except HTTPException:
    raise
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"商品詳情查詢失敗: {str(e)}")


# ==========================================
# 3. 會員收藏與降價追蹤 API (操作 EER ORel)
# ==========================================
@router.post("/favorites", status_code=201)
def add_or_update_favorite(payload: FavoriteCreate):
  """新增商品至個人收藏清單，或更新目標降價金額"""
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(
            'SELECT oid FROM radar_eer."user" WHERE student_id = %s;',
            (payload.student_id,),
        )
        user_row = cur.fetchone()
        if not user_row:
          raise HTTPException(
              status_code=404,
              detail=f"找不到學號為 {payload.student_id} 的會員",
          )
        user_oid = user_row["oid"]

        cur.execute(
            "SELECT item_oid FROM public.radar_itemlist WHERE item_oid = %s;",
            (payload.item_oid,),
        )
        if not cur.fetchone():
          raise HTTPException(
              status_code=404,
              detail=f"找不到編號為 {payload.item_oid} 的商品",
          )

        upsert_sql = """
                    INSERT INTO radar_eer.orel (oid1, oid2, rel_type, target_price, since)
                    VALUES (%s, %s, 'favorite', %s, CURRENT_TIMESTAMP)
                    ON CONFLICT (oid1, oid2, rel_type)
                    DO UPDATE SET
                        target_price = EXCLUDED.target_price,
                        since = CURRENT_TIMESTAMP
                    RETURNING oid1 AS user_oid, oid2 AS item_oid, target_price, since;
                """
        cur.execute(
            upsert_sql, (user_oid, payload.item_oid, payload.target_price)
        )
        record = cur.fetchone()
        conn.commit()

        return {
            "status": "success",
            "message": "已加入收藏並設定降價追蹤",
            "data": record,
        }
  except HTTPException:
    raise
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"收藏設定失敗: {str(e)}")


@router.get("/favorites/{student_id}")
def get_user_favorites(student_id: str):
  """查詢學生的所有收藏商品與降價達標狀態"""
  sql = """
        SELECT
            user_oid, student_id, item_oid, item_title,
            current_price, target_price, is_price_dropped,
            class_name, source_platform, post_url, favorited_at
        FROM public.radar_favorites
        WHERE student_id = %s
        ORDER BY favorited_at DESC;
    """
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(sql, (student_id,))
        favorites = cur.fetchall()
        return {
            "status": "success",
            "count": len(favorites),
            "data": favorites,
        }
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"收藏清單查詢失敗: {str(e)}")


@router.delete("/favorites")
def remove_favorite(
    student_id: str = Query(..., description="學生學號"),
    item_oid: int = Query(..., gt=0, description="要取消收藏的商品編號"),
):
  """從個人收藏清單中移除指定商品"""
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(
            'SELECT oid FROM radar_eer."user" WHERE student_id = %s;',
            (student_id,),
        )
        user_row = cur.fetchone()
        if not user_row:
          raise HTTPException(status_code=404, detail="找不到該學生帳號")

        cur.execute(
            """
            DELETE FROM radar_eer.orel
            WHERE oid1 = %s AND oid2 = %s AND rel_type = 'favorite'
            RETURNING oid2;
            """,
            (user_row["oid"], item_oid),
        )
        deleted = cur.fetchone()
        conn.commit()

        if not deleted:
          raise HTTPException(
              status_code=404, detail="該商品原本就不在收藏清單中"
          )

        return {"status": "success", "message": f"已取消收藏商品 {item_oid}"}
  except HTTPException:
    raise
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"取消收藏失敗: {str(e)}")


# ==========================================
# 4. 社群聯防：檢舉與回報已售出 API
# ==========================================
@router.post("/reports", status_code=201)
def submit_item_report(payload: ReportCreate):
  """提交商品已售出回報或違規檢舉（累積達門檻時自動隱藏下架）"""
  type_labels = {
      "sold": "已售出",
      "scam": "疑似詐騙",
      "invalid": "價格或資訊不實",
  }
  if payload.report_type not in type_labels:
    raise HTTPException(
        status_code=400, detail="無效的回報類型，請使用 sold、scam 或 invalid"
    )

  formatted_reason = f"[{type_labels[payload.report_type]}] {payload.detail.strip() or '無補充說明'}"

  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        # 1. 驗證學生學號
        cur.execute(
            'SELECT oid FROM radar_eer."user" WHERE student_id = %s;',
            (payload.student_id,),
        )
        user_row = cur.fetchone()
        if not user_row:
          raise HTTPException(
              status_code=404,
              detail=f"找不到學號為 {payload.student_id} 的會員",
          )
        user_oid = user_row["oid"]

        # 2. 驗證商品存在
        cur.execute(
            "SELECT oid, status FROM radar_eer.item WHERE oid = %s;",
            (payload.item_oid,),
        )
        item_row = cur.fetchone()
        if not item_row:
          raise HTTPException(
              status_code=404,
              detail=f"找不到編號為 {payload.item_oid} 的商品",
          )

        # 3. 檢查是否已回報過（防止同一人重複灌票）
        cur.execute(
            """
            SELECT since FROM radar_eer.orel
            WHERE oid1 = %s AND oid2 = %s AND rel_type = 'report';
            """,
            (user_oid, payload.item_oid),
        )
        existing = cur.fetchone()
        if existing:
          raise HTTPException(
              status_code=409,
              detail="你已經回報過此商品，每人每件商品限回報一次以防灌票",
          )

        # 4. 寫入 ORel 檢舉紀錄 (rel_type = 'report')
        cur.execute(
            """
            INSERT INTO radar_eer.orel (oid1, oid2, rel_type, reason, since)
            VALUES (%s, %s, 'report', %s, CURRENT_TIMESTAMP);
            """,
            (user_oid, payload.item_oid, formatted_reason),
        )

        # 5. 統計此商品目前累積的不同檢舉人數
        cur.execute(
            """
            SELECT COUNT(DISTINCT oid1) AS total_reports
            FROM radar_eer.orel
            WHERE oid2 = %s AND rel_type = 'report';
            """,
            (payload.item_oid,),
        )
        total_reports = cur.fetchone()["total_reports"]

        # 6. 若達到社群聯防門檻，自動變更商品狀態為 sold 或 hidden
        auto_hidden = False
        new_status = item_row["status"]
        if total_reports >= AUTO_HIDE_THRESHOLD and item_row["status"] == "active":
          new_status = "sold" if payload.report_type == "sold" else "hidden"
          cur.execute(
              "UPDATE radar_eer.item SET status = %s WHERE oid = %s;",
              (new_status, payload.item_oid),
          )
          auto_hidden = True

        conn.commit()

        return {
            "status": "success",
            "message": (
                f"已累積 {total_reports} 人回報，系統已自動將商品標記為「{new_status}」並隱藏！"
                if auto_hidden
                else f"感謝回報！目前累積 {total_reports}/{AUTO_HIDE_THRESHOLD} 人回報"
            ),
            "data": {
                "item_oid": payload.item_oid,
                "total_reports": total_reports,
                "threshold": AUTO_HIDE_THRESHOLD,
                "auto_hidden": auto_hidden,
                "current_status": new_status,
            },
        }
  except HTTPException:
    raise
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"回報提交失敗: {str(e)}")


@router.get("/reports")
def get_recent_reports():
  """查詢所有社群檢舉與已售出回報紀錄"""
  sql = """
        SELECT
            reporter_student_id, item_oid, item_title,
            current_item_status, reason, reported_at
        FROM public.radar_reports
        ORDER BY reported_at DESC
        LIMIT 50;
    """
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(sql)
        rows = cur.fetchall()
        return {"status": "success", "count": len(rows), "data": rows}
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"回報紀錄查詢失敗: {str(e)}")

@router.patch("/items/{item_oid}/restore")
def restore_radar_item(item_oid: int):
  """管理員/Demo 專用：清除檢舉紀錄並將商品恢復為未售出 (active) 狀態"""
  try:
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
      with conn.cursor() as cur:
        cur.execute(
            "UPDATE radar_eer.item SET status = 'active' WHERE oid = %s"
            " RETURNING oid;",
            (item_oid,),
        )
        if not cur.fetchone():
          raise HTTPException(
              status_code=404, detail=f"找不到編號為 {item_oid} 的商品"
          )

        cur.execute(
            "DELETE FROM radar_eer.orel WHERE oid2 = %s AND rel_type = 'report';",
            (item_oid,),
        )
        conn.commit()
        return {
            "status": "success",
            "message": f"商品 #{item_oid} 已恢復為未售出狀態並重置檢舉紀錄",
        }
  except HTTPException:
    raise
  except Exception as e:
    raise HTTPException(status_code=500, detail=f"還原失敗: {str(e)}")