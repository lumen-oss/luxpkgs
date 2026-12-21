defmodule Mix.Tasks.Luxpkgs.BackfillPackageLabels do
  use Mix.Task

  import Ecto.Query

  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Repo

  @shortdoc "Backfills package labels from release metadata"

  @moduledoc """
  Recomputes stored labels for every package from its latest non-yanked release
  metadata.

      mix luxpkgs.backfill_package_labels
  """

  @impl Mix.Task
  def run(args) do
    if args != [] do
      Mix.raise("Unexpected arguments: #{Enum.join(args, " ")}")
    end

    Mix.Task.run("app.start")

    packages =
      Package
      |> order_by([p], asc: p.id)
      |> preload(:labels)
      |> Repo.all()

    stats =
      Enum.reduce(packages, %{processed: length(packages), updated: 0}, fn package, stats ->
        before = MapSet.new(package.labels, & &1.slug)
        {:ok, labels} = Packages.sync_package_labels(package.id)
        after_labels = MapSet.new(labels, & &1.slug)

        if before == after_labels do
          stats
        else
          Map.update!(stats, :updated, &(&1 + 1))
        end
      end)

    Mix.shell().info("Processed: #{stats.processed}")
    Mix.shell().info("Updated: #{stats.updated}")
  end
end
