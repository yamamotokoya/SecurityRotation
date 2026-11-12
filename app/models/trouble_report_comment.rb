# トラブル報告へのコメント(TroubleReport の先頭も見る)
#
# 会社側(管理者)・現場側(現場の責任者)のどちらも、1つのトラブル報告に短いコメントを書き足せる。
# 「その後どうなったか」「取引先にはこう伝えた」などを、同じページに残していくためのもの。
# - BODY_MAX(500字)まで。チャットにはしないので、返信の入れ子は無く、古い順に並べるだけ
# - 書いた人(user・author_email・author_role)と日時を出す。ユーザーを消しても、メールと立場は文字で残る
# - 消せるのは書いた本人だけ(確認つき)。直すことはできない(書き直したいときは消して書き直す)
# - 書いた・消したときは、開いている画面に「新しくして」の合図を配る(TroubleReport.announce_to)
class TroubleReportComment < ApplicationRecord
  BODY_MAX = 500

  belongs_to :trouble_report
  belongs_to :user, optional: true

  normalizes :body, with: ->(text) { text.gsub("\r\n", "\n").strip }

  validates :body, presence: { message: "を書いてください" },
                   length: { maximum: BODY_MAX, message: "は%{count}字までにしてください" }

  after_commit :announce, on: %i[create destroy]

  def author_role_label = author_role == "admin" ? "管理者" : "現場の責任者"
  def written_by?(user) = user_id.present? && user_id == user&.id

  def write_author(user)
    self.user = user
    self.author_email = user.email_address
    self.author_role = user.role
  end

  private

  def announce = TroubleReport.announce_to(trouble_report.site)
end
