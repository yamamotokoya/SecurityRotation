# 登録なしで配る、無料のひな形(エクセル)。データベースには持たず、ここの一覧(ALL)とファイルで持つ(ROADMAP 2-3)。
#
# 配るアドレスは /templates/<slug>(TemplatesController)。押すとダウンロードになる(画面は無い)。
# 置いている場所: 現場の手引きの記事(break-rotation)の手動での組み方の表の下と記事の終わり、/guide の一覧。
#
# ひな形を足すとき:
# 1. ファイルを script/templates/ に置く(作成用のスクリプトも同じ場所に。作り直せるように)
# 2. 下の ALL に1行足す(slug・ファイル名・ダウンロードしたときの名前・数字の画面での名前)
#
# - slug は英小文字・数字・ハイフンだけ。あとから変えない(変えると /numbers の数が分かれる)
# - ダウンロードした数は DailyPageVisit の page「template/<slug>」で数える(数え方は紹介ページと同じ。
#   ロボット・先読み・ログインしている人は数えない)
# - ダウンロードのアドレスは sitemap に入れない(紹介するのは記事のほう)
FreeTemplate = Data.define(:slug, :file, :filename, :label) do
  def to_param = slug
  def path = "/templates/#{slug}"
  def file_path = Rails.root.join("script/templates", file)
  def visit_page = "template/#{slug}"
  def content_type = FreeTemplate::XLSX_CONTENT_TYPE
end

class FreeTemplate
  XLSX_CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

  ALL = [
    # 縦に時刻、横に名前、マスに配置場所。記入例・空の表(A4 横)・かんたん自動(数式)の3枚。
    # 作り直しは script/templates/build_rotation_sheet.py
    new(slug: "rotation-sheet", file: "rotation-sheet.xlsx", filename: "ローテポン_休憩回しの表のひな形.xlsx",
        label: "休憩回しの表（配置表）のひな形")
  ].freeze

  def self.all = ALL
  def self.find_by_slug(slug) = ALL.find { |template| template.slug == slug.to_s }
  def self.visit_pages = ALL.map(&:visit_page)
end
