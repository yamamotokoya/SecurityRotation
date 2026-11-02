# 現場ごとのデータ(配置場所・グループ・出勤など)。いつも今の現場
# (Current.site)のものだけを返し、作るときは今の現場に付ける。
#
# 画面のリクエストでは ApplicationController#set_site が必ず現場を決める。
# 決まらないまま検索したら、ほかの現場のデータを出すより何も返さないほうに倒す。
# コンソール・テストなどリクエストの外で Current.site が無いときは全件を見る。
module SiteScoped
  extend ActiveSupport::Concern

  included do
    belongs_to :site
    default_scope do
      if Current.site then where(site_id: Current.site.id)
      elsif Current.tenant_required then none
      else all
      end
    end
    before_validation { self.site ||= Current.site }
  end
end
