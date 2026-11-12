# トラブル報告の写真を返す。Active Storage の署名つき URL(漏れれば誰でも開ける)は使わず、
# 毎回ログインと見る権限(TroubleReportAccess)を確かめてから、この画面から中身を返す。
# ログインしていない人・個人プランの会社・ほかの会社・担当でない現場の人には見せない(見つからない扱い)。
# 保存してある写真は、作り直して位置情報を落とした版だけ(TroublePhoto の先頭)
class TroubleReportPhotosController < ApplicationController
  include TroubleReportAccess

  def show
    report = find_trouble_report(params[:trouble_report_id])
    attachment = report.photos_attachments.find(params[:id])
    blob = attachment.blob
    # ブラウザの手元にだけ置く(途中の中継サーバーには残さない)
    expires_in 1.hour, private: true
    send_data blob.download, type: blob.content_type, disposition: :inline, filename: blob.filename.to_s
  rescue ActiveStorage::FileNotFoundError
    # 記録はあるのにファイルが無い(バックアップから DB だけ戻したときなど)
    expires_now
    render "trouble_reports/photo_missing", status: :not_found
  end
end
