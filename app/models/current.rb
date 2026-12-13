class Current < ActiveSupport::CurrentAttributes
  attribute :session
  # ★ 追加: 管理者が今どの日付の配置・時間割を編集しているか
  # (ApplicationController#set_work_date で毎リクエスト設定する)。
  attribute :work_date
  # 夜勤の最中に開いて、既定の作業日を前の日(いま動いている夜勤の日)にしたとき true
  # (ApplicationController#follow_running_night_shift。画面に1行知らせる)
  attribute :running_night_shift
  # 今操作している現場(ApplicationController#set_site で設定する)。
  # 現場ごと・会社ごとのデータはこれで絞り込む(SiteScoped / OrganizationScoped)
  attribute :site
  # 今操作している勤務(SiteShift。勤務を分けた現場で、勤務のタブを選んだとき)。
  # 決まっていれば、ローテーション・出勤・その日の配置場所・名札の配置(WorkDay)をその勤務に絞る
  # (RotationGroup・Staff.attending_on・Post.activated_on・WorkDay の先頭)。分けていない現場では nil のまま
  attribute :site_shift
  # 画面のリクエスト中は true。現場が決まらないまま検索したら何も返さない
  attribute :tenant_required
  # この画面(リクエスト)の中で、基本の配置場所を埋めるかを確かめ終えた [現場ID, 日付] の一覧
  # (PostActivation.fill_base_posts_on!。配置場所の一覧で配置場所ごとに確かめ直さない)
  attribute :checked_post_days
  delegate :user, to: :session, allow_nil: true

  # リクエスト外(コンソール・ジョブ・テスト)で未設定の場合は今日として扱う
  def work_date
    attributes[:work_date] || Date.current
  end

  def organization
    site&.organization
  end

  def work_day
    WorkDay.for(work_date)
  end
end
