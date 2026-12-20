defmodule Luxpkgs.Packages.ReleaseTest do
  use Luxpkgs.DataCase, async: false

  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  setup {Req.Test, :verify_on_exit!}

  setup do
    old_endpoint = Application.get_env(:luxpkgs, :rockspec_verification_endpoint)

    Application.put_env(:luxpkgs, :rockspec_verification_endpoint,
      url: "http://verifier.test/verify",
      plug: {Req.Test, __MODULE__}
    )

    on_exit(fn ->
      if old_endpoint do
        Application.put_env(:luxpkgs, :rockspec_verification_endpoint, old_endpoint)
      else
        Application.delete_env(:luxpkgs, :rockspec_verification_endpoint)
      end
    end)

    :ok
  end

  defp verifier_response(status, body) do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(body)
    end)
  end

  defp release_changeset do
    Release.changeset(%Release{}, %{
      "package" => "demo-pkg",
      "version" => "1.0.0-1",
      "rockspec" => "rockspec content"
    })
  end

  test "stores metadata on a release" do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    metadata = %{"license" => "MIT", "dependencies" => ["lua >= 5.1"]}

    release = release_fixture(scope, package, metadata: metadata)

    assert Repo.get!(Release, release.id).metadata == metadata
  end

  test "defaults metadata to an empty map" do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release = release_fixture(scope, package)

    assert Repo.get!(Release, release.id).metadata == %{}
  end

  test "stores verifier metadata on a valid rockspec" do
    metadata = %{
      "summary" => "Demo package",
      "build_type" => "builtin",
      "dependencies" => ["lua >= 5.1"]
    }

    verifier_response(200, %{"message" => "Rockspec is valid", "metadata" => metadata})

    changeset = release_changeset()

    assert changeset.valid?
    assert Ecto.Changeset.get_change(changeset, :rockspec_path) == "demo-pkg-1.0.0-1.rockspec"
    assert Ecto.Changeset.get_change(changeset, :metadata) == metadata
  end

  test "stores an empty metadata map when the verifier omits metadata" do
    verifier_response(200, %{"message" => "Rockspec is valid"})

    changeset = release_changeset()

    assert changeset.valid?
    assert Ecto.Changeset.get_field(changeset, :metadata) == %{}
  end

  test "stores an empty metadata map when verifier metadata is not a map" do
    verifier_response(200, %{"message" => "Rockspec is valid", "metadata" => ["invalid"]})

    changeset = release_changeset()

    assert changeset.valid?
    assert Ecto.Changeset.get_field(changeset, :metadata) == %{}
  end

  test "returns an invalid rockspec error when the verifier rejects the rockspec" do
    verifier_response(422, %{"error" => "Rockspec is invalid"})

    changeset = release_changeset()

    refute changeset.valid?

    assert {"Invalid rockspec", _} = changeset.errors[:rockspec]
  end

  test "release_fixture persists optional metadata" do
    scope = user_scope_fixture()
    metadata = %{"summary" => "Fixture summary", "build_type" => "builtin"}

    release = release_fixture(scope, nil, metadata: metadata)

    assert Repo.get!(Release, release.id).metadata == metadata
  end
end
