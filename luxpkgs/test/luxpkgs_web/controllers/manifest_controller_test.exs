defmodule LuxpkgsWeb.ManifestControllerTest do
  use LuxpkgsWeb.ConnCase

  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Manifests
  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  setup do
    Manifests.reset()
    on_exit(fn -> Manifests.reset() end)
    :ok
  end

  describe "manifest files" do
    test "serves every format for every Lua version without authentication", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "manifest-pkg"})
      release_fixture(scope, package, version: "1.0.0-1")

      for filename <- manifest_filenames() do
        response = get(conn, "/#{filename}")
        assert response.status == 200
        assert get_resp_header(response, "content-type") == [expected_content_type(filename)]

        assert [last_modified] = get_resp_header(response, "last-modified")

        assert last_modified =~
                 ~r/^[A-Z][a-z]{2}, \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT$/

        case Path.extname(filename) do
          ".json" ->
            assert %{
                     "commands" => %{},
                     "modules" => %{},
                     "repository" => %{
                       "manifest-pkg" => %{
                         "1.0.0-1" => [%{"arch" => "rockspec"}]
                       }
                     }
                   } = Jason.decode!(response.resp_body)

          ".zip" ->
            assert {:ok, [{entry, _body}]} = :zip.unzip(response.resp_body, [:memory])
            assert to_string(entry) == Path.rootname(filename)

          _ ->
            assert response.resp_body =~ ~s(["manifest-pkg"])
            assert response.resp_body =~ ~s(arch = "rockspec")
        end
      end
    end

    test "supports HEAD requests", %{conn: conn} do
      response = head(conn, "/manifest.json")

      assert response.status == 200
      assert get_resp_header(response, "content-type") == ["application/json; charset=utf-8"]
      assert [_last_modified] = get_resp_header(response, "last-modified")
      assert response.resp_body == ""
    end

    test "returns 304 when If-Modified-Since matches Last-Modified", %{conn: conn} do
      first = get(conn, "/manifest.json")
      assert first.status == 200
      assert [last_modified] = get_resp_header(first, "last-modified")

      not_modified =
        conn
        |> put_req_header("if-modified-since", last_modified)
        |> get("/manifest.json")

      assert not_modified.status == 304
      assert get_resp_header(not_modified, "last-modified") == [last_modified]
      assert not_modified.resp_body == ""

      older =
        conn
        |> put_req_header("if-modified-since", "Wed, 01 Jan 2020 00:00:00 GMT")
        |> get("/manifest.json")

      assert older.status == 200

      invalid =
        conn
        |> put_req_header("if-modified-since", "not a valid date")
        |> get("/manifest.json")

      assert invalid.status == 200
    end

    test "returns 404 for unknown manifest files", %{conn: conn} do
      assert get(conn, "/manifest-5.6.json").status == 404
      assert get(conn, "/manifest-5.4.txt").status == 404
    end

    test "serves dev manifests under /dev", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "dev-manifest-pkg"})
      release_fixture(scope, package, version: "1.0.0-1")
      release_fixture(scope, package, version: "scm-1")

      for filename <- manifest_filenames() do
        response = get(conn, "/dev/#{filename}")
        assert response.status == 200
        assert get_resp_header(response, "content-type") == [expected_content_type(filename)]
        assert [_last_modified] = get_resp_header(response, "last-modified")

        case Path.extname(filename) do
          ".json" ->
            assert %{"repository" => %{"dev-manifest-pkg" => versions}} =
                     Jason.decode!(response.resp_body)

            assert Map.keys(versions) == ["scm-1"]

          ".zip" ->
            assert {:ok, [{entry, _body}]} = :zip.unzip(response.resp_body, [:memory])
            assert to_string(entry) == Path.rootname(filename)

          _ ->
            assert response.resp_body =~ ~s(["dev-manifest-pkg"])
            refute response.resp_body =~ ~s(["1.0.0-1"])
            assert response.resp_body =~ ~s(arch = "rockspec")
        end
      end
    end

    test "supports HEAD and conditional requests for dev manifests", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "dev-head-pkg"})
      release_fixture(scope, package, version: "scm-1")

      response = get(conn, "/dev/manifest.json")
      assert response.status == 200
      assert [last_modified] = get_resp_header(response, "last-modified")

      head_response = head(conn, "/dev/manifest.json")
      assert head_response.status == 200
      assert get_resp_header(head_response, "content-type") == ["application/json; charset=utf-8"]
      assert get_resp_header(head_response, "last-modified") == [last_modified]
      assert head_response.resp_body == ""

      not_modified =
        conn
        |> put_req_header("if-modified-since", last_modified)
        |> get("/dev/manifest.json")

      assert not_modified.status == 304
      assert get_resp_header(not_modified, "last-modified") == [last_modified]
      assert not_modified.resp_body == ""
    end
  end

  describe "rockspec files" do
    test "serves a rockspec at its LuaRocks URL and counts the download", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "rock-pkg"})
      content = ~s(return { package = "rock-pkg", version = "1.0.0-1" })
      release = release_fixture(scope, package, version: "1.0.0-1", rockspec: content)

      response = get(conn, "/#{release.rockspec_path}")

      assert response.status == 200
      assert response.resp_body == content
      assert Repo.get!(Release, release.id).download_count == 1
    end

    test "serves explicit dev version rockspecs", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "dev-rock-pkg"})
      content = ~s(return { package = "dev-rock-pkg", version = "scm-1" })

      release =
        release_fixture(scope, package, version: "scm-1", rockspec: content)

      for path <- ["/#{release.rockspec_path}", "/dev/#{release.rockspec_path}"] do
        response = get(conn, path)

        assert response.status == 200
        assert response.resp_body == content
      end
    end

    test "returns 404 for hidden packages and unknown rockspecs", %{conn: conn} do
      scope = user_scope_fixture()
      package = package_fixture(scope, %{name: "hidden-rock-pkg"})
      release = release_fixture(scope, package, version: "1.0.0-1")

      package
      |> Ecto.Changeset.change(status: :hidden)
      |> Repo.update!()

      assert get(conn, "/#{release.rockspec_path}").status == 404
      assert get(conn, "/dev/#{release.rockspec_path}").status == 404
      assert get(conn, "/missing-1.0.0-1.rockspec").status == 404
      assert get(conn, "/not-a-rockspec").status == 404
    end
  end

  defp manifest_filenames do
    for basename <- ["manifest" | Enum.map(~w(5.1 5.2 5.3 5.4 5.5), &"manifest-#{&1}")],
        extension <- ["", ".json", ".zip"] do
      basename <> extension
    end
  end

  defp expected_content_type(filename) do
    cond do
      String.ends_with?(filename, ".json") -> "application/json; charset=utf-8"
      String.ends_with?(filename, ".zip") -> "application/zip"
      true -> "text/x-lua; charset=utf-8"
    end
  end
end
