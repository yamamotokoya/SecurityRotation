# 試用中の案内メール(TrialMailDelivery の先頭)を、どの会社にどの案内を送ったかの記録。
# 1つの会社に同じ案内は1回だけ(会社と種類の組み合わせを一意にして、ジョブが何度動いても二重に送らない)
class CreateTrialMailDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :trial_mail_deliveries do |t|
      t.references :organization, null: false, foreign_key: true, index: false
      t.string :kind, null: false # getting_started / tips / trial_ending / trial_ended
      t.datetime :sent_at, null: false
      t.timestamps
    end
    add_index :trial_mail_deliveries, %i[organization_id kind], unique: true
  end
end
