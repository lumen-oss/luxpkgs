defmodule Luxpkgs.Packages.MetadataTest do
  use ExUnit.Case, async: true

  alias Luxpkgs.Packages.Metadata

  test "lua/1 reads the field or the dependency list" do
    assert Metadata.lua(%{"lua" => ">= 5.4"}) == ">= 5.4"
    assert Metadata.lua(%{"dependencies" => ["lua >= 5.1", "lpeg"]}) == "lua >= 5.1"
    assert Metadata.lua(%{}) == nil
  end

  test "platforms/1 labels known platforms and drops negated ones" do
    assert Metadata.platforms(%{"platforms" => ["linux", "!windows", "macosx", "freebsd"]}) ==
             ["Linux", "macOS", "freebsd"]

    assert Metadata.platforms(%{"platforms" => ["!windows"]}) == []
  end

  test "build/1 hides the builtin type" do
    assert Metadata.build(%{"build_type" => "builtin"}) == nil
    assert Metadata.build(%{"build_type" => "make"}) == "make"
    assert Metadata.build(%{}) == nil
  end

  test "labels/1 trims, dedupes and caps" do
    labels =
      Metadata.labels(%{
        "labels" => [" lua ", "lua", "", "testing", "cli", "neovim", "editor", "plugin"]
      })

    assert labels == ["lua", "testing", "cli", "neovim", "editor", "plugin"]
  end

  test "labels/1 truncates a long label" do
    [label] = Metadata.labels(%{"labels" => [String.duplicate("a", 40)]})

    assert String.length(label) == 24
    assert String.ends_with?(label, "...")
  end

  test "url/1 only keeps http and https URLs with a host" do
    assert Metadata.url("https://example.com/x") == "https://example.com/x"
    assert Metadata.url("http://example.com") == "http://example.com"
    assert Metadata.url("javascript:alert(1)") == nil
    assert Metadata.url("data:text/html,hi") == nil
    assert Metadata.url("/relative") == nil
    assert Metadata.url(nil) == nil
  end

  test "read/1 tolerates a missing release or metadata" do
    assert Metadata.read(nil) == %{}
    assert Metadata.read(%{metadata: %{"license" => "MIT"}}) == %{"license" => "MIT"}
    assert Metadata.read(%{metadata: nil}) == %{}
  end
end
