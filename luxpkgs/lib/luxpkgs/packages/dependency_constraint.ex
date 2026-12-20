defmodule Luxpkgs.Packages.DependencyConstraint do
  @version_chunk ~r/^[A-Za-z0-9._-]+$/
  @semver ~r/^(?<major>0|[1-9][0-9]*)[.](?<minor>0|[1-9][0-9]*)[.](?<patch>0|[1-9][0-9]*)(?:-(?<pre>[0-9A-Za-z-]+(?:[.][0-9A-Za-z-]+)*))?(?:[+](?<build>[0-9A-Za-z-]+(?:[.][0-9A-Za-z-]+)*))?$/

  def satisfies?(%Version{} = version, constraint),
    do: satisfies?(to_string(version), constraint)

  def satisfies?(version, constraint) when is_binary(version) and is_binary(constraint) do
    with {:ok, parsed_version} <- parse_version(version),
         {:ok, req} <- parse_req(constraint) do
      req_matches?(req, parsed_version)
    else
      _ -> false
    end
  end

  def satisfies?(_version, _constraint), do: false

  def compare_versions(left, right) do
    with {:ok, parsed_left} <- parse_version_input(left),
         {:ok, parsed_right} <- parse_version_input(right) do
      compare_parsed_versions(parsed_left, parsed_right)
    end
  end

  defp parse_version_input(%Version{} = version), do: parse_version(to_string(version))
  defp parse_version_input(version) when is_binary(version), do: parse_version(version)
  defp parse_version_input(_version), do: :error

  defp parse_version(text) do
    with {:ok, modrev, specrev} <- split_specrev(text) do
      case modrev do
        "scm" ->
          {:ok, %{kind: :dev, name: "scm", specrev: specrev}}

        "dev" ->
          {:ok, %{kind: :dev, name: "dev", specrev: specrev}}

        base ->
          case parse_semver(correct_version_string(base)) do
            {:ok, semver} -> {:ok, Map.merge(semver, %{specrev: specrev})}
            :error -> {:ok, %{kind: :string, modrev: base, specrev: specrev}}
          end
      end
    end
  end

  defp split_specrev(text) do
    case :binary.matches(text, "-") do
      [] ->
        {:ok, text, 1}

      matches ->
        {position, 1} = List.last(matches)
        prefix = binary_part(text, 0, position)
        suffix = binary_part(text, position + 1, byte_size(text) - position - 1)

        if Regex.match?(~r/^[0-9]*$/, suffix) do
          case Integer.parse(suffix) do
            {value, ""} when value >= 0 and value <= 65_535 -> {:ok, prefix, value}
            _ -> :error
          end
        else
          {:ok, text, 1}
        end
    end
  end

  defp correct_version_string(version) do
    version
    |> append_minor_patch_if_missing()
    |> correct_prerelease_version_string()
  end

  defp append_minor_patch_if_missing(version) do
    if dot_count(version) < 2 do
      append_minor_patch_if_missing(version <> ".0")
    else
      version
    end
  end

  defp correct_prerelease_version_string(version) do
    if String.contains?(version, "-") do
      version
    else
      parts = String.split(version, ".")

      case parts do
        [major, minor, patch | rest] when rest != [] ->
          Enum.join([major, minor, patch], ".") <> "-" <> Enum.join(rest, ".")

        _ ->
          version
      end
    end
  end

  defp parse_semver(version) do
    case Regex.named_captures(@semver, version) do
      nil ->
        :error

      %{"major" => major, "minor" => minor, "patch" => patch, "pre" => pre, "build" => build} ->
        with {:ok, pre_segments} <- parse_pre(pre) do
          {:ok,
           %{
             kind: :semver,
             major: String.to_integer(major),
             minor: String.to_integer(minor),
             patch: String.to_integer(patch),
             pre: pre_segments,
             build: build
           }}
        end
    end
  end

  defp parse_pre(""), do: {:ok, []}

  defp parse_pre(pre) do
    segments = String.split(pre, ".")

    if Enum.all?(segments, &valid_pre_segment?/1) do
      {:ok,
       Enum.map(segments, fn segment ->
         if Regex.match?(~r/^[0-9]+$/, segment) do
           {:num, String.to_integer(segment)}
         else
           {:alpha, segment}
         end
       end)}
    else
      :error
    end
  end

  defp valid_pre_segment?(segment) do
    segment != "" and
      Regex.match?(~r/^[0-9A-Za-z-]+$/, segment) and
      not (Regex.match?(~r/^[0-9]+$/, segment) and String.starts_with?(segment, "0") and
             String.length(segment) > 1)
  end

  defp parse_req(constraint) do
    corrected = constraint |> String.trim() |> correct_version_req_str()

    if String.contains?(corrected, "~=") or String.contains?(corrected, "!=") do
      parse_except_req(corrected)
    else
      fallback =
        corrected
        |> String.trim_leading("=")
        |> String.trim_leading("@")
        |> String.trim()

      case parse_version_req(corrected) do
        {:ok, %{kind: :any} = req} ->
          {:ok, req}

        {:ok, req} ->
          {:ok, req}

        :error ->
          case fallback do
            "scm" -> {:ok, %{kind: :dev, name: "scm"}}
            "dev" -> {:ok, %{kind: :dev, name: "dev"}}
            version -> {:ok, %{kind: :string, modrev: version}}
          end
      end
    end
  end

  defp correct_version_req_str(text) do
    ~r/[A-Za-z0-9._-]+|[^A-Za-z0-9._-]+/u
    |> Regex.scan(text)
    |> List.flatten()
    |> Enum.map(fn chunk ->
      if Regex.match?(@version_chunk, chunk) and chunk not in ["dev", "scm"] do
        chunk
        |> trim_specrev()
        |> correct_prerelease_version_string()
      else
        chunk
      end
    end)
    |> Enum.join()
  end

  defp trim_specrev(version_str) do
    case :binary.matches(version_str, "-") do
      [] ->
        version_str

      matches ->
        {position, 1} = List.last(matches)

        suffix =
          binary_part(version_str, position + 1, byte_size(version_str) - position - 1)

        if Regex.match?(~r/^[0-9]*$/, suffix) do
          binary_part(version_str, 0, position)
        else
          version_str
        end
    end
  end

  defp parse_except_req(text) do
    clauses =
      text
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    result =
      Enum.reduce_while(clauses, {:ok, [], []}, fn clause, {:ok, constraints, excluded} ->
        cond do
          String.starts_with?(clause, "~=") ->
            version = clause |> String.replace_prefix("~=", "") |> String.trim()

            case parse_excluded_semver(version) do
              {:ok, excluded_version} ->
                {:cont, {:ok, constraints, [excluded_version | excluded]}}

              :error ->
                {:halt, :error}
            end

          String.starts_with?(clause, "!=") ->
            version = clause |> String.replace_prefix("!=", "") |> String.trim()

            case parse_excluded_semver(version) do
              {:ok, excluded_version} ->
                {:cont, {:ok, constraints, [excluded_version | excluded]}}

              :error ->
                {:halt, :error}
            end

          true ->
            {:cont, {:ok, [clause | constraints], excluded}}
        end
      end)

    with {:ok, constraints, excluded} <- result do
      constraint_text = constraints |> Enum.reverse() |> Enum.join(", ")

      base_req =
        if constraint_text == "" do
          {:ok, %{kind: :semver, comparators: []}}
        else
          case parse_version_req(constraint_text) do
            {:ok, %{kind: :semver} = req} -> {:ok, req}
            {:ok, %{kind: :any}} -> {:ok, %{kind: :semver, comparators: []}}
            :error -> :error
          end
        end

      with {:ok, req} <- base_req do
        {:ok, %{kind: :semver_except, req: req, excluded: Enum.reverse(excluded)}}
      end
    end
  end

  defp parse_excluded_semver(version) do
    case parse_semver(correct_version_string(version)) do
      {:ok, parsed} -> {:ok, parsed}
      :error -> :error
    end
  end

  defp parse_version_req(text) do
    unescaped = decode_html_entities(text)

    transformed =
      cond do
        String.starts_with?(unescaped, "~>") ->
          parse_pessimistic(unescaped)

        String.starts_with?(unescaped, "@") ->
          {:ok, "=" <> binary_part(unescaped, 1, byte_size(unescaped) - 1)}

        String.starts_with?(unescaped, "==") ->
          {:ok, binary_part(unescaped, 1, byte_size(unescaped) - 1)}

        Regex.match?(~r/^[A-Za-z0-9]/, unescaped) ->
          {:ok, "=" <> unescaped}

        true ->
          {:ok, unescaped}
      end

    with {:ok, transformed} <- transformed,
         {:ok, comparators} <- parse_semver_req(transformed) do
      if comparators == [] do
        {:ok, %{kind: :any}}
      else
        {:ok, %{kind: :semver, comparators: comparators}}
      end
    end
  end

  defp decode_html_entities(text) do
    text
    |> String.replace("&gt;", ">")
    |> String.replace("&lt;", "<")
    |> String.replace("&amp;", "&")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
  end

  defp parse_pessimistic(version_constraint) do
    min_version_str =
      version_constraint
      |> binary_part(2, byte_size(version_constraint) - 2)
      |> String.trim()

    with {:ok, min_version} <- parse_semver(correct_version_string(min_version_str)) do
      max_version =
        case dot_count(min_version_str) do
          0 -> %{min_version | major: min_version.major + 1}
          1 -> %{min_version | minor: min_version.minor + 1}
          _ -> %{min_version | patch: min_version.patch + 1}
        end

      {:ok, ">= #{format_semver(min_version)}, < #{format_semver(max_version)}"}
    end
  end

  defp format_semver(version) do
    base = "#{version.major}.#{version.minor}.#{version.patch}"

    if version.pre == [] do
      base
    else
      base <> "-" <> format_pre(version.pre)
    end
  end

  defp format_pre(segments) do
    segments
    |> Enum.map(fn
      {:num, value} -> Integer.to_string(value)
      {:alpha, value} -> value
    end)
    |> Enum.join(".")
  end

  defp dot_count(text) do
    text |> :binary.matches(".") |> length()
  end

  defp parse_semver_req(text) do
    trimmed = String.trim(text)

    cond do
      trimmed == "" ->
        :error

      trimmed == "*" ->
        {:ok, []}

      true ->
        trimmed
        |> String.split(",", trim: false)
        |> Enum.reduce_while({:ok, []}, fn clause, {:ok, comparators} ->
          case parse_comparator(String.trim(clause)) do
            {:ok, comparator} -> {:cont, {:ok, [comparator | comparators]}}
            :error -> {:halt, :error}
          end
        end)
        |> case do
          {:ok, comparators} -> {:ok, Enum.reverse(comparators)}
          :error -> :error
        end
    end
  end

  defp parse_comparator(clause) do
    {op, version_text} = extract_req_op(clause)

    cond do
      version_text == "" ->
        :error

      version_text == "*" ->
        if op == nil do
          {:ok, %{op: :wildcard, major: nil, minor: nil, patch: nil, pre: []}}
        else
          :error
        end

      String.ends_with?(version_text, ".*") ->
        parse_wildcard_comparator(op, String.trim_trailing(version_text, ".*"))

      true ->
        parse_regular_comparator(op, version_text)
    end
  end

  defp extract_req_op(clause) do
    operators = ["==", ">=", "<=", "~", "^", ">", "<", "="]

    case Enum.find(operators, &String.starts_with?(clause, &1)) do
      nil ->
        {nil, String.trim(clause)}

      operator ->
        version_text =
          clause
          |> String.replace_prefix(operator, "")
          |> String.trim()

        {operator_to_atom(operator), version_text}
    end
  end

  defp operator_to_atom("=="), do: :exact
  defp operator_to_atom("="), do: :exact
  defp operator_to_atom(">="), do: :greater_eq
  defp operator_to_atom("<="), do: :less_eq
  defp operator_to_atom(">"), do: :greater
  defp operator_to_atom("<"), do: :less
  defp operator_to_atom("~"), do: :tilde
  defp operator_to_atom("^"), do: :caret

  defp parse_wildcard_comparator(nil, prefix) do
    case parse_partial_numbers(prefix) do
      {:ok, major, minor, patch} ->
        {:ok, %{op: :wildcard, major: major, minor: minor, patch: patch, pre: []}}

      :error ->
        :error
    end
  end

  defp parse_wildcard_comparator(_op, _prefix), do: :error

  defp parse_regular_comparator(op, version_text) do
    case String.split(version_text, "-", parts: 2) do
      [main] ->
        with {:ok, major, minor, patch} <- parse_partial_numbers(main) do
          {:ok,
           %{
             op: op || :caret,
             major: major,
             minor: minor,
             patch: patch,
             pre: []
           }}
        end

      [main, pre] ->
        with {:ok, major, minor, patch} <- parse_partial_numbers(main),
             true <- patch != nil,
             {:ok, pre_segments} <- parse_pre(pre) do
          {:ok,
           %{
             op: op || :caret,
             major: major,
             minor: minor,
             patch: patch,
             pre: pre_segments
           }}
        else
          _ -> :error
        end
    end
  end

  defp parse_partial_numbers(text) do
    parts = String.split(text, ".")

    with true <- length(parts) >= 1 and length(parts) <= 3,
         {:ok, numbers} <- parse_numeric_parts(parts) do
      case numbers do
        [major] -> {:ok, major, nil, nil}
        [major, minor] -> {:ok, major, minor, nil}
        [major, minor, patch] -> {:ok, major, minor, patch}
      end
    else
      _ -> :error
    end
  end

  defp parse_numeric_parts(parts) do
    Enum.reduce_while(parts, {:ok, []}, fn part, {:ok, acc} ->
      if Regex.match?(~r/^(0|[1-9][0-9]*)$/, part) do
        {:cont, {:ok, [String.to_integer(part) | acc]}}
      else
        {:halt, :error}
      end
    end)
    |> case do
      {:ok, numbers} -> {:ok, Enum.reverse(numbers)}
      :error -> :error
    end
  end

  defp req_matches?(%{kind: :any}, _version), do: true

  defp req_matches?(%{kind: :semver, comparators: comparators}, %{kind: :semver} = version) do
    Enum.all?(comparators, &comparator_matches?(&1, version))
  end

  defp req_matches?(
         %{kind: :semver_except, req: req, excluded: excluded},
         %{kind: :semver} = version
       ) do
    not Enum.any?(excluded, &same_base_version?(&1, version)) and req_matches?(req, version)
  end

  defp req_matches?(%{kind: :dev, name: name}, %{kind: :dev, name: name}), do: true

  defp req_matches?(%{kind: :string, modrev: modrev}, %{kind: :string, modrev: modrev}),
    do: true

  defp req_matches?(_req, _version), do: false

  defp same_base_version?(left, right) do
    left.major == right.major and left.minor == right.minor and left.patch == right.patch and
      pre_equal?(left.pre, right.pre)
  end

  defp pre_equal?(left, right), do: cmp_pre_segments(left, right) == :eq

  defp comparator_matches?(%{op: op} = comparator, version) do
    case op do
      :exact -> matches_exact?(comparator, version)
      :wildcard -> matches_exact?(comparator, version)
      :greater -> matches_greater?(comparator, version)
      :greater_eq -> matches_greater?(comparator, version) or matches_exact?(comparator, version)
      :less -> matches_less?(comparator, version)
      :less_eq -> matches_less?(comparator, version) or matches_exact?(comparator, version)
      :tilde -> matches_tilde?(comparator, version)
      :caret -> matches_caret?(comparator, version)
    end
  end

  defp matches_exact?(comparator, version) do
    cond do
      comparator.major == nil -> true
      version.major != comparator.major -> false
      comparator.minor != nil and version.minor != comparator.minor -> false
      comparator.patch != nil and version.patch != comparator.patch -> false
      true -> pre_equal?(version.pre, comparator.pre)
    end
  end

  defp matches_greater?(comparator, version) do
    if version.major != comparator.major do
      version.major > comparator.major
    else
      case comparator.minor do
        nil ->
          false

        minor ->
          if version.minor != minor do
            version.minor > minor
          else
            case comparator.patch do
              nil ->
                false

              patch ->
                if version.patch != patch do
                  version.patch > patch
                else
                  cmp_prerelease(version.pre, comparator.pre) == :gt
                end
            end
          end
      end
    end
  end

  defp matches_less?(comparator, version) do
    if version.major != comparator.major do
      version.major < comparator.major
    else
      case comparator.minor do
        nil ->
          false

        minor ->
          if version.minor != minor do
            version.minor < minor
          else
            case comparator.patch do
              nil ->
                false

              patch ->
                if version.patch != patch do
                  version.patch < patch
                else
                  cmp_prerelease(version.pre, comparator.pre) == :lt
                end
            end
          end
      end
    end
  end

  defp matches_tilde?(comparator, version) do
    cond do
      version.major != comparator.major ->
        false

      comparator.minor != nil and version.minor != comparator.minor ->
        false

      comparator.patch != nil and version.patch != comparator.patch ->
        version.patch > comparator.patch

      true ->
        cmp_prerelease(version.pre, comparator.pre) != :lt
    end
  end

  defp matches_caret?(comparator, version) do
    cond do
      version.major != comparator.major ->
        false

      comparator.minor == nil ->
        true

      true ->
        minor = comparator.minor

        case comparator.patch do
          nil ->
            if comparator.major > 0 do
              version.minor >= minor
            else
              version.minor == minor
            end

          patch ->
            cond do
              comparator.major > 0 ->
                cond do
                  version.minor != minor -> version.minor > minor
                  version.patch != patch -> version.patch > patch
                  true -> cmp_prerelease(version.pre, comparator.pre) != :lt
                end

              minor > 0 ->
                cond do
                  version.minor != minor -> false
                  version.patch != patch -> version.patch > patch
                  true -> cmp_prerelease(version.pre, comparator.pre) != :lt
                end

              true ->
                if version.minor != minor or version.patch != patch do
                  false
                else
                  cmp_prerelease(version.pre, comparator.pre) != :lt
                end
            end
        end
    end
  end

  defp cmp_prerelease([], []), do: :eq
  defp cmp_prerelease([], [_ | _]), do: :lt
  defp cmp_prerelease([_ | _], []), do: :gt
  defp cmp_prerelease(left, right), do: cmp_pre_segments(left, right)

  defp cmp_pre_segments([], []), do: :eq
  defp cmp_pre_segments([], [_ | _]), do: :lt
  defp cmp_pre_segments([_ | _], []), do: :gt

  defp cmp_pre_segments([left | rest_left], [right | rest_right]) do
    case cmp_pre_segment(left, right) do
      :eq -> cmp_pre_segments(rest_left, rest_right)
      ordering -> ordering
    end
  end

  defp cmp_pre_segment({:num, left}, {:num, right}), do: compare_terms(left, right)
  defp cmp_pre_segment({:num, _left}, {:alpha, _right}), do: :lt
  defp cmp_pre_segment({:alpha, _left}, {:num, _right}), do: :gt
  defp cmp_pre_segment({:alpha, left}, {:alpha, right}), do: compare_terms(left, right)

  defp compare_parsed_versions(%{kind: :semver} = left, %{kind: :semver} = right) do
    case compare_semver_base(left, right) do
      :eq -> compare_terms(left.specrev, right.specrev)
      ordering -> ordering
    end
  end

  defp compare_parsed_versions(%{kind: :dev} = left, %{kind: :dev} = right) do
    case compare_terms(left.specrev, right.specrev) do
      :eq -> compare_terms(left.name, right.name)
      ordering -> ordering
    end
  end

  defp compare_parsed_versions(%{kind: :string} = left, %{kind: :string} = right) do
    case compare_terms(left.specrev, right.specrev) do
      :eq -> compare_terms(left.modrev, right.modrev)
      ordering -> ordering
    end
  end

  defp compare_parsed_versions(%{kind: :dev}, %{kind: :semver}), do: :gt
  defp compare_parsed_versions(%{kind: :semver}, %{kind: :dev}), do: :lt
  defp compare_parsed_versions(%{kind: :semver}, %{kind: :string}), do: :gt
  defp compare_parsed_versions(%{kind: :string}, %{kind: :semver}), do: :lt
  defp compare_parsed_versions(%{kind: :dev}, %{kind: :string}), do: :gt
  defp compare_parsed_versions(%{kind: :string}, %{kind: :dev}), do: :lt

  defp compare_semver_base(left, right) do
    case compare_terms(
           {left.major, left.minor, left.patch},
           {right.major, right.minor, right.patch}
         ) do
      :eq -> cmp_prerelease(left.pre, right.pre)
      ordering -> ordering
    end
  end

  defp compare_terms(left, right) when left < right, do: :lt
  defp compare_terms(left, right) when left > right, do: :gt
  defp compare_terms(_left, _right), do: :eq
end
