defmodule BezgelorModules.TestSupport.CreateThings do
  use Ecto.Migration

  def change do
    create table(:things, primary_key: false) do
      add(:id, :integer, primary_key: true)
    end
  end
end
