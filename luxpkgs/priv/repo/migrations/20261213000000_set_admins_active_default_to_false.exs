defmodule Luxpkgs.Repo.Migrations.SetAdminsActiveDefaultToFalse do
  use Ecto.Migration

  def change do
    alter table(:admins) do
      modify :active, :boolean, null: false, default: false
    end
  end
end
