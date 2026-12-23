defmodule Luxpkgs.Repo.Migrations.AddKindToLabels do
  use Ecto.Migration

  def up do
    alter table(:labels) do
      add :kind, :string, null: false, default: "generic"
    end

    create constraint(:labels, :labels_kind_check, check: "kind IN ('generic', 'ecosystem')")

    execute """
    UPDATE labels
    SET kind = 'ecosystem'
    WHERE LOWER(TRIM(name)) LIKE 'ecosystem:%'
      AND TRIM(SUBSTRING(TRIM(name) FROM 11)) <> ''
    """
  end

  def down do
    drop constraint(:labels, :labels_kind_check)

    alter table(:labels) do
      remove :kind
    end
  end
end
