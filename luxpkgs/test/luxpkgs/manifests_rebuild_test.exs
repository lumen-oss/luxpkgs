defmodule Luxpkgs.ManifestsRebuildTest do
  use Luxpkgs.DataCase, async: false

  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.AdminFixtures
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Manifests
  alias Luxpkgs.Packages

  setup {Req.Test, :verify_on_exit!}

  setup do
    Manifests.reset()
    previous_storage = Application.get_env(:luxpkgs, :rockspec_storage)
    previous_endpoint = Application.get_env(:luxpkgs, :rockspec_verification_endpoint)

    storage =
      Path.join(
        System.tmp_dir!(),
        "luxpkgs_manifest_rebuild_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(storage)
    Application.put_env(:luxpkgs, :rockspec_storage, storage)

    Application.put_env(:luxpkgs, :rockspec_verification_endpoint,
      url: "http://verifier.test/verify",
      plug: {Req.Test, __MODULE__}
    )

    on_exit(fn ->
      Manifests.reset()
      restore_env(:rockspec_storage, previous_storage)
      restore_env(:rockspec_verification_endpoint, previous_endpoint)
      File.rm_rf!(storage)
    end)

    :ok
  end

  test "rebuilds manifests when adding, yanking, and unyanking releases" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "hook-release-pkg"})
    Manifests.rebuild()
    stub_verifier(%{"lua" => ">= 5.1", "labels" => ["Web Framework"]})
    upload = upload_for("hook-release-pkg-1.0.0-1.rockspec", "return { }")

    assert {:ok, release} =
             Packages.add_release(scope, package, %{
               "package" => package.name,
               "version" => "1.0.0-1",
               "rockspec" => upload
             })

    assert versions("manifest.json", package) == ["1.0.0-1"]
    assert versions("manifest-5.1.json", package) == ["1.0.0-1"]

    package = Luxpkgs.Repo.preload(package, :labels)
    assert Enum.map(package.labels, & &1.name) == ["Web Framework"]

    assert {:ok, yanked} = Packages.yank_release(scope, release)
    assert versions("manifest.json", package) == []
    assert versions("manifest-5.1.json", package) == []

    assert {:ok, _release} = Packages.unyank_release(scope, yanked)
    assert versions("manifest.json", package) == ["1.0.0-1"]
    assert versions("manifest-5.1.json", package) == ["1.0.0-1"]
  end

  test "rebuilds manifests when package visibility changes" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "hook-mod-pkg"})
    release = release_fixture(scope, package, version: "1.0.0-1")
    admin = admin_fixture(%{role: :admin})

    assert versions("manifest.json", package) == ["1.0.0-1"]

    assert {:ok, hidden} = Packages.hide_package(admin, package)
    assert versions("manifest.json", package) == []

    assert {:ok, active} = Packages.unhide_package(admin, hidden)
    assert versions("manifest.json", package) == ["1.0.0-1"]

    assert {:ok, removed} = Packages.remove_package(admin, active)
    assert versions("manifest.json", package) == []

    assert {:ok, restored} = Packages.restore_package(admin, removed)
    assert versions("manifest.json", package) == ["1.0.0-1"]

    assert {:ok, _hidden} = Packages.flag_oversized_source(restored, release.rockspec_path)
    assert versions("manifest.json", package) == []
  end

  defp stub_verifier(metadata) do
    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(conn, %{"message" => "Rockspec is valid", "metadata" => metadata})
    end)
  end

  defp upload_for(filename, content) do
    path =
      Path.join(
        System.tmp_dir!(),
        "luxpkgs_manifest_#{System.unique_integer([:positive])}-#{filename}"
      )

    File.write!(path, content)

    on_exit(fn -> File.rm(path) end)

    %Plug.Upload{path: path, filename: filename, content_type: "text/plain"}
  end

  defp versions(filename, package) do
    {:ok, %{body: body}} = Manifests.get(filename)

    body
    |> Jason.decode!()
    |> get_in(["repository", package.name])
    |> case do
      nil -> []
      versions -> versions |> Map.keys() |> Enum.sort()
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:luxpkgs, key)
  defp restore_env(key, value), do: Application.put_env(:luxpkgs, key, value)
end
