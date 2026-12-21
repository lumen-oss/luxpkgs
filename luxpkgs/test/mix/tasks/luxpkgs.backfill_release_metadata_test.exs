defmodule Mix.Tasks.Luxpkgs.BackfillReleaseMetadataTest do
  use Luxpkgs.DataCase, async: false

  import ExUnit.CaptureIO
  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Manifests
  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  setup {Req.Test, :verify_on_exit!}

  setup do
    Manifests.reset()
    previous_storage = Application.get_env(:luxpkgs, :rockspec_storage)
    previous_endpoint = Application.get_env(:luxpkgs, :rockspec_parse_endpoint)

    storage =
      Path.join(
        System.tmp_dir!(),
        "luxpkgs_backfill_metadata_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(storage)
    Application.put_env(:luxpkgs, :rockspec_storage, storage)

    Application.put_env(:luxpkgs, :rockspec_parse_endpoint,
      url: "http://verifier.test/parse",
      plug: {Req.Test, __MODULE__}
    )

    on_exit(fn ->
      Manifests.reset()
      restore_env(:rockspec_storage, previous_storage)
      restore_env(:rockspec_parse_endpoint, previous_endpoint)
      File.rm_rf!(storage)
    end)

    %{storage: storage}
  end

  test "backfills metadata and preserves release timestamps" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"summary" => "Backfilled", "build_type" => "builtin"}
    stub_parser(fn _rockspec -> {:ok, metadata} end)

    release =
      release_fixture(scope, package, version: "1.0.0-1", rockspec: "valid rockspec")

    old_time = ~U[2025-01-01 00:00:00Z]

    Repo.update_all(from(r in Release, where: r.id == ^release.id),
      set: [inserted_at: old_time, updated_at: old_time]
    )

    output = run_task()

    assert output =~ "Processed: 1"
    assert output =~ "Updated: 1"
    assert output =~ "Skipped: 0"
    assert output =~ "Missing rockspecs: 0"

    stored = Repo.get!(Release, release.id)
    assert stored.metadata == metadata
    assert stored.inserted_at == old_time
    assert stored.updated_at == old_time
  end

  test "is idempotent across repeated runs" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"summary" => "Backfilled"}
    stub_parser(fn _rockspec -> {:ok, metadata} end)

    release =
      release_fixture(scope, package, version: "1.0.0-1", rockspec: "valid rockspec")

    first_output = run_task()
    assert first_output =~ "Updated: 1"

    second_output = run_task()
    assert second_output =~ "Processed: 1"
    assert second_output =~ "Updated: 0"
    assert second_output =~ "Skipped: 1"
    assert Repo.get!(Release, release.id).metadata == metadata
  end

  test "rebuilds manifests after backfilling metadata" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "backfill-hook-pkg"})
    stub_parser(fn _rockspec -> {:ok, %{"dependencies" => ["lua >= 5.4"]}} end)
    release_fixture(scope, package, version: "1.0.0-1", rockspec: "valid rockspec")

    {:ok, %{body: before_body}} = Manifests.get("manifest-5.1.json")
    assert before_body =~ "backfill-hook-pkg"

    output = run_task()
    assert output =~ "Updated: 1"

    {:ok, %{body: after_lua51}} = Manifests.get("manifest-5.1.json")
    {:ok, %{body: after_lua54}} = Manifests.get("manifest-5.4.json")
    refute after_lua51 =~ "backfill-hook-pkg"
    assert after_lua54 =~ "backfill-hook-pkg"
  end

  test "dry run reports changes without persisting them" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"summary" => "Backfilled"}
    stub_parser(fn _rockspec -> {:ok, metadata} end)

    release =
      release_fixture(scope, package, version: "1.0.0-1", rockspec: "valid rockspec")

    output = run_task(["--dry-run"])

    assert output =~ "Updated: 1"
    assert output =~ "Dry run: no releases were updated."
    assert Repo.get!(Release, release.id).metadata == %{}
  end

  test "limit processes only the first releases" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"summary" => "Backfilled"}
    stub_parser(fn _rockspec -> {:ok, metadata} end)

    first =
      release_fixture(scope, package, version: "1.0.0-1", rockspec: "first rockspec")

    second =
      release_fixture(scope, package, version: "1.0.0-2", rockspec: "second rockspec")

    output = run_task(["--limit", "1"])

    assert output =~ "Processed: 1"
    assert output =~ "Updated: 1"
    assert Repo.get!(Release, first.id).metadata == metadata
    assert Repo.get!(Release, second.id).metadata == %{}
  end

  test "skips missing files and invalid rockspecs without stopping", %{storage: storage} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"summary" => "Backfilled"}

    missing =
      release_fixture(scope, package, version: "1.0.0-1", rockspec: "missing rockspec")

    invalid =
      release_fixture(scope, package, version: "1.0.0-2", rockspec: "bad rockspec")

    valid =
      release_fixture(scope, package, version: "1.0.0-3", rockspec: "good rockspec")

    File.rm!(Path.join(storage, missing.rockspec_path))

    stub_parser(fn
      "bad rockspec" -> :invalid
      "good rockspec" -> {:ok, metadata}
    end)

    output = run_task()

    assert output =~ "Processed: 3"
    assert output =~ "Updated: 1"
    assert output =~ "Skipped: 1"
    assert output =~ "Missing rockspecs: 1"
    assert Repo.get!(Release, valid.id).metadata == metadata
    assert Repo.get!(Release, invalid.id).metadata == %{}
    assert Repo.get!(Release, missing.id).metadata == %{}
  end

  test "rejects invalid options and unexpected arguments" do
    assert_raise Mix.Error, ~r/--limit must be a positive integer/, fn ->
      Mix.Tasks.Luxpkgs.BackfillReleaseMetadata.run(["--limit", "0"])
    end

    assert_raise Mix.Error, ~r/Unexpected arguments/, fn ->
      Mix.Tasks.Luxpkgs.BackfillReleaseMetadata.run(["extra"])
    end

    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      Mix.Tasks.Luxpkgs.BackfillReleaseMetadata.run(["--bogus"])
    end
  end

  test "refreshes package labels after backfilling metadata" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"labels" => ["Web Framework"]}
    stub_parser(fn _rockspec -> {:ok, metadata} end)
    release_fixture(scope, package, version: "1.0.0-1", rockspec: "valid rockspec")

    assert run_task() =~ "Updated: 1"

    labels =
      Luxpkgs.Packages.Package
      |> Repo.get!(package.id)
      |> Repo.preload(:labels)
      |> Map.fetch!(:labels)
      |> Enum.map(& &1.name)

    assert labels == ["Web Framework"]
  end

  defp stub_parser(handler) do
    Req.Test.stub(__MODULE__, fn conn ->
      case handler.(conn.body_params["rockspec"]) do
        {:ok, metadata} ->
          Req.Test.json(conn, %{"metadata" => metadata})

        :invalid ->
          conn
          |> Plug.Conn.put_status(422)
          |> Req.Test.json(%{"error" => "invalid rockspec"})
      end
    end)
  end

  defp run_task(args \\ []) do
    capture_io(fn ->
      Mix.Tasks.Luxpkgs.BackfillReleaseMetadata.run(args)
    end)
  end

  defp restore_env(key, nil), do: Application.delete_env(:luxpkgs, key)
  defp restore_env(key, value), do: Application.put_env(:luxpkgs, key, value)
end
