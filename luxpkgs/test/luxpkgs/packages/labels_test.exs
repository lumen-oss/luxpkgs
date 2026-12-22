defmodule Luxpkgs.Packages.LabelsTest do
  use ExUnit.Case, async: true

  alias Luxpkgs.Packages.Labels

  test "normalizes labels into display names, slugs, and generic kinds" do
    assert Labels.normalize([" Web Framework ", "web_framework", "JSON-API", "  ", nil, 123]) == [
             %{name: "Web Framework", slug: "web-framework", kind: :generic},
             %{name: "JSON-API", slug: "json-api", kind: :generic}
           ]
  end

  test "recognizes ecosystem labels and keeps the namespace in the slug" do
    assert Labels.normalize(["ecosystem:neorg", "Ecosystem:LuaSQL", "ecosystem:Web Framework"]) ==
             [
               %{name: "ecosystem:neorg", slug: "ecosystem-neorg", kind: :ecosystem},
               %{name: "Ecosystem:LuaSQL", slug: "ecosystem-luasql", kind: :ecosystem},
               %{
                 name: "ecosystem:Web Framework",
                 slug: "ecosystem-web-framework",
                 kind: :ecosystem
               }
             ]
  end

  test "deduplicates ecosystem and generic labels separately by slug" do
    assert Labels.normalize(["ecosystem:neorg", "neorg", "ecosystem:Neorg"]) == [
             %{name: "ecosystem:neorg", slug: "ecosystem-neorg", kind: :ecosystem},
             %{name: "neorg", slug: "neorg", kind: :generic}
           ]
  end

  test "drops malformed ecosystem labels" do
    assert Labels.normalize(["ecosystem:", "ecosystem:   ", "ecosystem: !!!", "ecosystem:neorg"]) ==
             [
               %{name: "ecosystem:neorg", slug: "ecosystem-neorg", kind: :ecosystem}
             ]
  end

  test "keeps hyphens inside labels" do
    assert Labels.normalize(["real-time"]) == [
             %{name: "real-time", slug: "real-time", kind: :generic}
           ]
  end

  test "turns punctuation into hyphens and trims them" do
    assert Labels.normalize(["Hello, World!"]) == [
             %{name: "Hello, World!", slug: "hello-world", kind: :generic}
           ]
  end

  test "drops overlong labels" do
    overlong = String.duplicate("a", 33)
    valid = String.duplicate("b", 32)

    assert Labels.normalize([overlong, valid]) == [
             %{name: valid, slug: valid, kind: :generic}
           ]
  end

  test "caps labels at ten" do
    labels = for index <- 1..12, do: "label-#{index}"

    assert Labels.normalize(labels) |> length() == 10
  end

  test "returns an empty list for non-list input" do
    assert Labels.normalize(nil) == []
    assert Labels.normalize(%{"labels" => ["web"]}) == []
  end
end
