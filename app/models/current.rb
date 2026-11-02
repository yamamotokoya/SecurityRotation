class Current < ActiveSupport::CurrentAttributes
  attribute :session
  # ★ 追加: 管理者が今どの日付の配置・時間割を編集しているか
  # (ApplicationController#set_work_date で毎リクエスト設定する)。
  attribute :work_date
  # 今操作している現場(ApplicationController#set_site で設定する)。
  # 現場ごと・会社ごとのデータはこれで絞り込む(SiteScoped / OrganizationScoped)
  attribute :site
  # 画面のリクエスト中は true。現場が決まらないまま検索したら何も返さない
  attribute :tenant_required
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
