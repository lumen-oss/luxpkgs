defmodule LuxpkgsWeb.PageController do
  use LuxpkgsWeb, :controller

  def javascript_required(conn, _params) do
    conn
    |> put_root_layout(false)
    |> render(:javascript_required)
  end
end
