defmodule FloorControl.Router do
  use Plug.Router

  plug(:match)
  plug(Plug.Parsers, parsers: [:json], json_decoder: Jason)
  plug(:dispatch)

  post "/groups/:group_id/floor" do
    server = {:via, Registry, {FloorRegistry, group_id}}

    case conn.body_params do
      %{"userId" => user_id} when is_binary(user_id) and user_id != "" ->
        FloorControl.FloorServer.ensure_started(group_id)
        priority = Map.get(conn.body_params, "priority", 0)

        case FloorControl.FloorServer.obtain(server, user_id, priority) do
          :ok ->
            send_json(conn, 200, %{message: "Floor obtained by #{user_id} for group #{group_id}"})

          {:error, :conflict, holder} ->
            send_json(conn, 409, %{
              message: "Floor is currently held by #{holder} for group #{group_id}"
            })
        end

      _ ->
        send_json(conn, 400, %{message: "Invalid request: userId is required"})
    end
  end

  get "/groups/:group_id/floor" do
    server = {:via, Registry, {FloorRegistry, group_id}}

    case Registry.lookup(FloorRegistry, group_id) do
      [] ->
        send_json(conn, 200, %{holder: nil, priority: 0})

      [{pid, _}] ->
        holder_info = FloorControl.FloorServer.get_holder(server)
        send_json(conn, 200, %{holder: holder_info.holder, priority: holder_info.priority})
    end
  end

  delete "/groups/:group_id/floor/:user_id" do
    server = {:via, Registry, {FloorRegistry, group_id}}

    case FloorControl.FloorServer.release(server, user_id) do
      :ok ->
        send_json(conn, 200, %{message: "Floor released by #{user_id} for group #{group_id}"})

      {:error, :forbidden, _holder} ->
        send_json(conn, 403, %{
          message: "User #{user_id} does not hold the floor for group #{group_id}"
        })
    end
  end

  defp send_json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, Jason.encode!(body))
  end

  match _ do
    send_resp(conn, 404, "Not found")
  end
end
