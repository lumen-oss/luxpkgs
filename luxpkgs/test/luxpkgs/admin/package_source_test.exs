defmodule Luxpkgs.Admin.PackageSourceTest do
  use ExUnit.Case, async: false

  alias Luxpkgs.Admin.PackageSource
  alias Luxpkgs.Packages.Release

  setup do
    previous = Application.get_env(:luxpkgs, :rockspec_storage)
    root = Path.join(System.tmp_dir!(), "luxpkgs_package_source_test")
    Application.put_env(:luxpkgs, :rockspec_storage, root)
    File.rm_rf!(root)
    File.mkdir_p!(root)

    on_exit(fn ->
      File.rm_rf!(root)
      Application.put_env(:luxpkgs, :rockspec_storage, previous)
    end)

    %{root: root}
  end

  test "reads a rockspec inside the storage directory", %{root: root} do
    File.write!(Path.join(root, "demo-1.0.0.rockspec"), "return { name = 'demo' }")

    assert {:ok, source} =
             PackageSource.read(%Release{rockspec_path: "demo-1.0.0.rockspec"})

    assert source.filename == "demo-1.0.0.rockspec"
    assert source.kind == :rockspec
    assert source.content == "return { name = 'demo' }"
  end

  test "detects lux.toml sources", %{root: root} do
    File.write!(Path.join(root, "demo-1.0.0.toml"), "name = \"demo\"")

    assert {:ok, %{kind: :lux_toml}} =
             PackageSource.read(%Release{rockspec_path: "demo-1.0.0.toml"})
  end

  test "does not read files outside the storage directory", %{root: _root} do
    outside = Path.join(System.tmp_dir!(), "outside-source.rockspec")
    File.write!(outside, "secret")
    on_exit(fn -> File.rm(outside) end)

    assert {:error, :missing_file} =
             PackageSource.read(%Release{rockspec_path: "../outside-source.rockspec"})
  end

  test "rejects absolute paths and nested paths", %{root: root} do
    File.write!(Path.join(root, "inside.rockspec"), "inside")
    File.mkdir_p!(Path.join(root, "nested"))
    File.write!(Path.join(root, "nested/inside.rockspec"), "nested")

    assert {:error, :missing_file} = PackageSource.read(%Release{rockspec_path: "/etc/passwd"})

    assert {:error, :missing_file} =
             PackageSource.read(%Release{rockspec_path: "nested/inside.rockspec"})
  end

  test "rejects symlinks that escape the storage directory", %{root: root} do
    outside =
      Path.join(System.tmp_dir!(), "linked-source-#{System.unique_integer([:positive])}.rockspec")

    File.write!(outside, "secret")
    on_exit(fn -> File.rm(outside) end)

    File.ln_s!(outside, Path.join(root, "link-1.0.0.rockspec"))

    assert {:error, :missing_file} =
             PackageSource.read(%Release{rockspec_path: "link-1.0.0.rockspec"})
  end

  test "rejects files larger than 2 MB", %{root: root} do
    File.write!(Path.join(root, "large-1.0.0.rockspec"), String.duplicate("a", 2_097_153))

    assert {:error, :too_large} =
             PackageSource.read(%Release{rockspec_path: "large-1.0.0.rockspec"})
  end

  test "returns an error when the file is missing" do
    assert {:error, :missing_file} =
             PackageSource.read(%Release{rockspec_path: "missing-1.0.0.rockspec"})
  end
end
