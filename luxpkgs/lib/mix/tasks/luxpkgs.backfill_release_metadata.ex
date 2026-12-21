defmodule Mix.Tasks.Luxpkgs.BackfillReleaseMetadata do
  use Mix.Task

  import Ecto.Query

  alias Luxpkgs.Manifests
  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.DependencyGraph
  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  @shortdoc "Backfills release metadata from stored rockspecs"

  @moduledoc """
  Reads stored rockspecs, asks the rockspec verifier for their metadata, and
  stores it on each release.

      mix luxpkgs.backfill_release_metadata --dry-run --limit 1
  """

  @impl Mix.Task
  def run(args) do
    {opts, argv, invalid} =
      OptionParser.parse(args, strict: [limit: :integer, dry_run: :boolean])

    if argv != [] do
      Mix.raise("Unexpected arguments: #{Enum.join(argv, " ")}")
    end

    if invalid != [] do
      Mix.raise("Invalid options: #{format_invalid(invalid)}")
    end

    limit = Keyword.get(opts, :limit)

    if limit != nil and limit < 1 do
      Mix.raise("--limit must be a positive integer.")
    end

    dry_run = Keyword.get(opts, :dry_run, false)

    Mix.Task.run("app.start")

    stats = backfill(limit, dry_run)

    if not dry_run and stats.updated > 0 do
      DependencyGraph.invalidate()
      Manifests.rebuild()
    end

    print_summary(stats, dry_run)
  end

  defp backfill(limit, dry_run) do
    releases =
      Release
      |> order_by([r], asc: r.id)
      |> maybe_limit(limit)
      |> Repo.all()

    {stats, affected_package_ids} =
      Enum.reduce(
        releases,
        {%{processed: length(releases), updated: 0, skipped: 0, missing: 0}, MapSet.new()},
        fn release, {stats, affected} ->
          case process_release(release, dry_run) do
            {:updated, package_id} ->
              {Map.update!(stats, :updated, &(&1 + 1)), MapSet.put(affected, package_id)}

            :skipped ->
              {Map.update!(stats, :skipped, &(&1 + 1)), affected}

            :missing ->
              {Map.update!(stats, :missing, &(&1 + 1)), affected}
          end
        end
      )

    if not dry_run do
      Enum.each(affected_package_ids, fn package_id ->
        {:ok, _labels} = Packages.sync_package_labels(package_id)
      end)
    end

    stats
  end

  defp maybe_limit(query, nil), do: query
  defp maybe_limit(query, limit), do: limit(query, ^limit)

  defp process_release(release, dry_run) do
    with {:ok, rockspec_text} <- read_rockspec(release),
         {:ok, metadata} <- parse_metadata(rockspec_text) do
      if release.metadata == metadata do
        :skipped
      else
        unless dry_run do
          Release
          |> where([r], r.id == ^release.id)
          |> Repo.update_all(set: [metadata: metadata])
        end

        {:updated, release.package_id}
      end
    else
      {:error, :missing} -> :missing
      {:error, :invalid} -> :skipped
    end
  end

  defp read_rockspec(%Release{rockspec_path: path}) when is_binary(path) do
    storage = Application.get_env(:luxpkgs, :rockspec_storage)
    full_path = storage |> Path.join(Path.basename(path)) |> Path.expand()

    case File.read(full_path) do
      {:ok, content} -> {:ok, content}
      {:error, _reason} -> {:error, :missing}
    end
  end

  defp read_rockspec(_release), do: {:error, :missing}

  defp parse_metadata(rockspec_text) do
    endpoint = Application.get_env(:luxpkgs, :rockspec_parse_endpoint)

    case Req.post(endpoint, json: %{rockspec: rockspec_text}) do
      {:ok, %Req.Response{status: 200, body: %{"metadata" => metadata}}} when is_map(metadata) ->
        {:ok, metadata}

      {:ok, %Req.Response{status: 200}} ->
        {:error, :invalid}

      {:ok, %Req.Response{status: 422}} ->
        {:error, :invalid}

      {:ok, %Req.Response{status: status}} ->
        Mix.raise("Rockspec parser returned unexpected status #{status}")

      {:error, reason} ->
        Mix.raise("Could not reach rockspec parser: #{inspect(reason)}")
    end
  end

  defp print_summary(stats, dry_run) do
    Mix.shell().info("Processed: #{stats.processed}")
    Mix.shell().info("Updated: #{stats.updated}")
    Mix.shell().info("Skipped: #{stats.skipped}")
    Mix.shell().info("Missing rockspecs: #{stats.missing}")

    if dry_run do
      Mix.shell().info("Dry run: no releases were updated.")
    end
  end

  defp format_invalid(invalid) do
    Enum.map_join(invalid, ", ", fn {option, value} -> "#{option}=#{value}" end)
  end
end
