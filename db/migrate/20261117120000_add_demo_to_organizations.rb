# 登録なしで触れる見本(DemoSite の先頭)。
# - demo_expires_at: 見本の会社が消える日時。入っている会社が見本(Organization#demo?)
# - signup_source: 申し込みの来た元。見本から申し込んだ会社は "demo"(/numbers の「見本から申し込んだ」)
class AddDemoToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :demo_expires_at, :datetime
    add_index :organizations, :demo_expires_at
    add_column :organizations, :signup_source, :string
  end
end
