defmodule LuxpkgsWeb.ManifestController do
  use LuxpkgsWeb, :controller

  alias Luxpkgs.Manifests

  @http_date ~r/^[A-Za-z]{3}, (\d{2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$/
  @months %{
    "Jan" => 1,
    "Feb" => 2,
    "Mar" => 3,
    "Apr" => 4,
    "May" => 5,
    "Jun" => 6,
    "Jul" => 7,
    "Aug" => 8,
    "Sep" => 9,
    "Oct" => 10,
    "Nov" => 11,
    "Dec" => 12
  }

  def show(conn, _params) do
    filename = conn.assigns.filename

    case Manifests.get(filename) do
      {:ok, entry} ->
        last_modified = http_date(entry.last_modified)

        if not_modified?(conn, entry.last_modified) do
          conn
          |> put_resp_header("last-modified", last_modified)
          |> send_resp(:not_modified, "")
        else
          conn
          |> put_resp_header("last-modified", last_modified)
          |> put_resp_content_type(entry.content_type, charset(entry.content_type))
          |> send_resp(:ok, entry.body)
        end

      :error ->
        send_resp(conn, :not_found, "")
    end
  end

  defp not_modified?(conn, last_modified) do
    with [value] <- get_req_header(conn, "if-modified-since"),
         {:ok, since} <- parse_http_date(value) do
      DateTime.compare(since, last_modified) != :lt
    else
      _ -> false
    end
  end

  defp http_date(%DateTime{} = datetime) do
    datetime
    |> DateTime.truncate(:second)
    |> Calendar.strftime("%a, %d %b %Y %H:%M:%S GMT")
  end

  defp parse_http_date(value) do
    case Regex.run(@http_date, String.trim(value), capture: :all_but_first) do
      [day, month, year, hour, minute, second] ->
        with {:ok, month} <- Map.fetch(@months, month),
             {:ok, naive} <-
               NaiveDateTime.new(
                 String.to_integer(year),
                 month,
                 String.to_integer(day),
                 String.to_integer(hour),
                 String.to_integer(minute),
                 String.to_integer(second)
               ),
             {:ok, datetime} <- DateTime.from_naive(naive, "Etc/UTC") do
          {:ok, datetime}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp charset("application/zip"), do: nil
  defp charset(_content_type), do: "utf-8"
end
