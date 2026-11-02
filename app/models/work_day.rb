# 1日分の作業データ。自動配置画面の割り当て結果(assignments)と、どのポストにも
# 割り当てられなかった待機メンバー(unassigned_staff_ids)、最後に選んだ方針を
# 日付ごとに保持する。
#
# assignments は { "ポストID(文字列)" => [スタッフID, ...] } の形式
# (以前 session[:assignments] に入れていたものと同じ形)。
class WorkDay < ApplicationRecord
  include SiteScoped
  validates :date, presence: true, uniqueness: { scope: :site_id }
  validates :share_token, uniqueness: true, allow_nil: true

  # ★ 追加: 隊員向けの閲覧専用リンクのトークンを発行する。既に発行済みなら
  # 作り直すので、古いリンクは見られなくなる(誤って送った相手への公開を
  # 止めたいときの再発行に使う)。
  def issue_share_token!
    update!(share_token: SecureRandom.base58(24))
  end

  # 指定日の WorkDay を返す。無ければ空の状態で作成する。
  def self.for(date)
    find_or_create_by!(date: date)
  rescue ActiveRecord::RecordNotUnique
    retry
  end
end
