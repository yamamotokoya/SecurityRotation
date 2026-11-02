# 会社(契約の単位) → 現場(時間割を作る単位)の2段に分ける。
#
# - 会社単位: ユーザー・スタッフの名簿・資格
# - 現場単位: 配置場所・ローテーショングループ・NGペア・ひな形・日ごとの作業データ・出勤
# - スタッフの備考とスコア補正は「その現場での」情報として site_staffs に移す
#
# 既存のデータは、会社「自社」・現場「現場1」を1つずつ作ってそこへ付ける。
# モデルには現場での絞り込み(default_scope)が付くので、ここでは SQL で直接書き換える。
class CreateOrganizationsAndSites < ActiveRecord::Migration[8.1]
  SITE_TABLES = %i[posts rotation_groups ng_pairs day_templates work_days work_histories].freeze
  ORGANIZATION_TABLES = %i[users staffs qualifications].freeze

  def up
    create_table :organizations do |t|
      t.string :name, null: false
      t.timestamps
    end

    create_table :sites do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.timestamps
    end

    create_table :site_staffs do |t|
      t.references :site, null: false, foreign_key: true
      t.references :staff, null: false, foreign_key: true
      t.text :notes
      t.integer :score_adjustment
      t.timestamps
    end
    add_index :site_staffs, %i[site_id staff_id], unique: true

    create_table :site_memberships do |t|
      t.references :site, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :site_memberships, %i[site_id user_id], unique: true

    add_column :users, :role, :string, null: false, default: "manager"
    ORGANIZATION_TABLES.each { |table| add_reference table, :organization, foreign_key: true }
    SITE_TABLES.each { |table| add_reference table, :site, foreign_key: true }

    migrate_existing_data

    ORGANIZATION_TABLES.each { |table| change_column_null table, :organization_id, false }
    SITE_TABLES.each { |table| change_column_null table, :site_id, false }

    remove_index :staffs, :employee_number
    add_index :staffs, %i[organization_id employee_number], unique: true
    remove_index :qualifications, :name
    add_index :qualifications, %i[organization_id name], unique: true
    remove_index :day_templates, :name
    add_index :day_templates, %i[site_id name], unique: true
    remove_index :work_days, :date
    add_index :work_days, %i[site_id date], unique: true
    add_index :work_histories, %i[site_id staff_id work_date]

    remove_column :staffs, :notes
    remove_column :staffs, :score_adjustment
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def migrate_existing_data
    has_data = (ORGANIZATION_TABLES + SITE_TABLES).any? { |table| select_value("SELECT 1 FROM #{table} LIMIT 1") }
    return unless has_data

    now = connection.quote(Time.current)
    organization_id = insert("INSERT INTO organizations (name, created_at, updated_at) VALUES ('自社', #{now}, #{now})")
    site_id = insert("INSERT INTO sites (organization_id, name, created_at, updated_at) VALUES (#{organization_id}, '現場1', #{now}, #{now})")

    ORGANIZATION_TABLES.each { |table| execute("UPDATE #{table} SET organization_id = #{organization_id}") }
    SITE_TABLES.each { |table| execute("UPDATE #{table} SET site_id = #{site_id}") }
    execute("UPDATE users SET role = 'admin'")
    execute(<<~SQL)
      INSERT INTO site_staffs (site_id, staff_id, notes, score_adjustment, created_at, updated_at)
      SELECT #{site_id}, id, notes, score_adjustment, #{now}, #{now} FROM staffs
    SQL
  end
end
