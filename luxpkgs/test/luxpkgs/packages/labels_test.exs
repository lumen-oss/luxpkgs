defmodule Luxpkgs.Packages.LabelsTest do
  use ExUnit.Case, async: true

  alias Luxpkgs.Packages.Labels

  test "normalizes labels into display names and slugs" do
    assert Labels.normalize([" Web Framework ", "web_framework", "JSON-API", "  ", nil, 123]) == [
             %{name: "Web Framework", slug: "web-framework"},
             %{name: "JSON-API", slug: "json-api"}
           ]
  end

  test "keeps hyphens inside labels" do
    assert Labels.normalize(["real-time"]) == [%{name: "real-time", slug: "real-time"}]
  end

  test "turns punctuation into hyphens and trims them" do
    assert Labels.normalize(["Hello, World!"]) == [
             %{name: "Hello, World!", slug: "hello-world"}
           ]
  end

  test "drops overlong labels" do
    overlong = String.duplicate("a", 33)
    valid = String.duplicate("b", 32)

    assert Labels.normalize([overlong, valid]) == [%{name: valid, slug: valid}]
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
