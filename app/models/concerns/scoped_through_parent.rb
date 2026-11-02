# 現場・会社の列を持たない子テーブル(コマ・例外配置・グループの所属など)を、
# 親(グループ・配置場所・スタッフ)を通して今の現場・会社のものだけに絞る。
#
#   scoped_through :rotation_group  # => where(rotation_group_id: 今の現場のグループ)
#
# 親の default_scope(SiteScoped / OrganizationScoped)をそのまま使う。
module ScopedThroughParent
  extend ActiveSupport::Concern

  class_methods do
    def scoped_through(parent)
      default_scope do
        if Current.site
          reflection = reflect_on_association(parent)
          where(reflection.foreign_key => reflection.klass.select(:id))
        elsif Current.tenant_required then none
        else all
        end
      end
    end
  end
end
