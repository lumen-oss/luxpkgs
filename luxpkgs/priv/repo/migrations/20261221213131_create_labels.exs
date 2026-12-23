defmodule Luxpkgs.Repo.Migrations.CreateLabels do
  use Ecto.Migration

  def change do
    create table(:labels) do
      add :name, :string, null: false
      add :slug, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:labels, [:slug])

    create table(:package_labels) do
      add :package_id, references(:packages, on_delete: :delete_all), null: false
      add :label_id, references(:labels, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:package_labels, [:package_id, :label_id])
    create index(:package_labels, [:label_id])
  end
end
