defmodule Luxpkgs.Packages.Label do
  use Ecto.Schema

  schema "labels" do
    field :name, :string
    field :slug, :string
    field :kind, Ecto.Enum, values: [:generic, :ecosystem], default: :generic

    many_to_many :packages, Luxpkgs.Packages.Package,
      join_through: "package_labels",
      on_replace: :delete

    timestamps(type: :utc_datetime)
  end
end
