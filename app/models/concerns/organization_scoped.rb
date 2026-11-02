# 会社ごとのデータ(スタッフの名簿・資格)。SiteScoped の会社版で、
# 今の会社(Current.organization)のものだけを返す。
module OrganizationScoped
  extend ActiveSupport::Concern

  included do
    belongs_to :organization
    default_scope do
      if Current.organization then where(organization_id: Current.organization.id)
      elsif Current.tenant_required then none
      else all
      end
    end
    before_validation { self.organization ||= Current.organization }
  end
end
