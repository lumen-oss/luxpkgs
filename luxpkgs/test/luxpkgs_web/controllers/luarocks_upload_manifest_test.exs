defmodule LuxpkgsWeb.LuaRocksUploadManifestTest do
  use LuxpkgsWeb.ConnCase

  import Luxpkgs.AccountsFixtures

  alias Luxpkgs.Manifests

  setup {Req.Test, :verify_on_exit!}

  setup do
    Manifests.reset()
    previous_storage = Application.get_env(:luxpkgs, :rockspec_storage)
    previous_parse = Application.get_env(:luxpkgs, :rockspec_parse_endpoint)

    previous_verify =
      Application.get_env(:luxpkgs, :rockspec_verification_endpoint)

    storage =
      Path.join(
        System.tmp_dir!(),
        "luxpkgs_upload_manifest_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(storage)
    Application.put_env(:luxpkgs, :rockspec_storage, storage)

    Application.put_env(:luxpkgs, :rockspec_parse_endpoint,
      url: "http://verifier.test/parse",
      plug: {Req.Test, __MODULE__}
    )

    Application.put_env(:luxpkgs, :rockspec_verification_endpoint,
      url: "http://verifier.test/verify",
      plug: {Req.Test, __MODULE__}
    )

    on_exit(fn ->
      Manifests.reset()
      restore_env(:rockspec_storage, previous_storage)
      restore_env(:rockspec_parse_endpoint, previous_parse)
      restore_env(:rockspec_verification_endpoint, previous_verify)
      File.rm_rf!(storage)
    end)

    :ok
  end

  test "uploading a rockspec rebuilds the public manifest", %{conn: conn} do
    Req.Test.stub(__MODULE__, fn conn ->
      case conn.request_path do
        "/parse" ->
          Req.Test.json(conn, %{
            "package" => "upload-hook-pkg",
            "version" => "1.0.0-1",
            "summary" => "Hook pkg",
            "description" => "Desc"
          })

        "/verify" ->
          Req.Test.json(conn, %{
            "message" => "Rockspec is valid",
            "metadata" => %{"lua" => ">= 5.1", "labels" => ["Upload Hook"]}
          })
      end
    end)

    path =
      Path.join(
        System.tmp_dir!(),
        "luxpkgs_upload_hook_#{System.unique_integer([:positive])}.rockspec"
      )

    File.write!(path, "return { }")
    on_exit(fn -> File.rm(path) end)

    upload = %Plug.Upload{
      path: path,
      filename: "upload-hook-pkg-1.0.0-1.rockspec",
      content_type: "text/plain"
    }

    user = user_fixture()
    Manifests.rebuild()

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> post("/api/1/#{jwt(user)}/upload", %{"rockspec_file" => upload})

    body = json_response(conn, 200)
    assert body["is_new"] == true
    assert body["module"]["name"] == "upload-hook-pkg"
    assert body["version"]["version_name"] == "1.0.0-1"

    package =
      Luxpkgs.Repo.get_by!(Luxpkgs.Packages.Package, name: "upload-hook-pkg")
      |> Luxpkgs.Repo.preload(:labels)

    assert Enum.map(package.labels, & &1.name) == ["Upload Hook"]

    manifest_conn = get(build_conn(), "/manifest.json")
    manifest = json_response(manifest_conn, 200)

    assert manifest["repository"]["upload-hook-pkg"]["1.0.0-1"] == [
             %{"arch" => "rockspec"}
           ]
  end

  defp jwt(user) do
    {:ok, token, _claims} =
      Luxpkgs.Guardian.encode_and_sign(user, %{
        "allowed_packages" => nil,
        "write_restriction" => false,
        "require_tfa" => false
      })

    token
  end

  defp restore_env(key, nil), do: Application.delete_env(:luxpkgs, key)
  defp restore_env(key, value), do: Application.put_env(:luxpkgs, key, value)
end
