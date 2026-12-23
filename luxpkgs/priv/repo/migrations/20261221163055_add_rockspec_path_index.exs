defmodule Luxpkgs.Repo.Migrations.AddRockspecPathIndex do
  use Ecto.Migration

  def change do
    create index(:releases, [:rockspec_path])
  end
end
