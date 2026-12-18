defmodule LuxpkgsRockspecVerifierWeb.VerifyControllerTest do
  use LuxpkgsRockspecVerifierWeb.ConnCase, async: false

  @max_rockspec_bytes 48 * 1024
  @kong_fixture Path.expand("../../fixtures/kong-3.9.4-0.rockspec", __DIR__)

  defp kong_rockspec, do: File.read!(@kong_fixture)

  defp json_post(conn, path, params) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, params)
  end

  test "accepts a real rockspec larger than the old 2.5 KB limit", %{conn: conn} do
    rockspec = kong_rockspec()
    assert byte_size(rockspec) > 32_768
    assert byte_size(rockspec) < @max_rockspec_bytes

    conn =
      json_post(conn, ~p"/verify", %{
        rockspec: rockspec,
        package: "kong",
        version: "3.9.4-0"
      })

    assert %{"message" => "Rockspec is valid", "metadata" => metadata} =
             json_response(conn, 200)

    assert metadata["summary"] =~ "Kong is a scalable"
    assert metadata["homepage"] == "https://konghq.com"
    assert metadata["license"] == "Apache 2.0"
    assert metadata["platforms"] == ["linux", "macosx"]
    assert metadata["build_type"] == "builtin"
    assert "inspect == 3.1.3" in metadata["dependencies"]
  end

  test "parses a real rockspec larger than the old 2.5 KB limit", %{conn: conn} do
    conn = json_post(conn, ~p"/parse", %{rockspec: kong_rockspec()})

    assert %{"package" => "kong", "version" => "3.9.4-0", "metadata" => metadata} =
             json_response(conn, 200)

    assert metadata["license"] == "Apache 2.0"
  end

  test "ignores recursive metadata without crashing", %{conn: conn} do
    rockspec = """
    rockspec_format = "3.0"
    package = "p"
    version = "1.0.0"
    source = { url = "https://example.com/x.tar.gz" }
    build = { type = "builtin" }
    description = {}
    description.summary = description
    """

    conn =
      json_post(conn, ~p"/verify", %{
        rockspec: rockspec,
        package: "p",
        version: "1.0.0"
      })

    assert %{"message" => "Rockspec is valid", "metadata" => %{"build_type" => "builtin"}} =
             json_response(conn, 200)
  end

  test "rejects memory-exhausting Lua without crashing the verifier" do
    bomb = """
    rockspec_format = "3.0"
    package = "p"
    version = "1.0.0"
    source = { url = "https://example.com/x.tar.gz" }
    build = { type = "builtin" }
    local s = "a"
    for i = 1, 24 do s = s .. s end
    description = { summary = s }
    """

    conn =
      json_post(build_conn(), ~p"/verify", %{rockspec: bomb, package: "p", version: "1.0.0"})

    assert json_response(conn, 422) == %{"error" => "Rockspec is invalid"}

    conn = json_post(build_conn(), ~p"/parse", %{rockspec: bomb})
    assert json_response(conn, 422) == %{"error" => "invalid rockspec"}

    valid = """
    rockspec_format = "3.0"
    package = "p"
    version = "1.0.0"
    source = { url = "https://example.com/x.tar.gz" }
    build = { type = "builtin" }
    """

    conn =
      json_post(build_conn(), ~p"/verify", %{
        rockspec: valid,
        package: "p",
        version: "1.0.0"
      })

    assert %{"message" => "Rockspec is valid", "metadata" => %{"build_type" => "builtin"}} =
             json_response(conn, 200)
  end

  test "rejects a rockspec larger than 48 KB", %{conn: conn} do
    rockspec = String.duplicate("a", @max_rockspec_bytes + 1)

    conn =
      json_post(conn, ~p"/verify", %{
        rockspec: rockspec,
        package: "kong",
        version: "3.9.4-0"
      })

    assert json_response(conn, 400) == %{"error" => "Invalid parameters"}
  end
end
