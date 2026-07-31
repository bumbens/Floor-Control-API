defmodule FloorControl.Router do
  use Plug.Router

  # match the route -> parse JSON body -> dispatch to the matched handler.
  plug(:match)
  plug(Plug.Parsers, parsers: [:json], json_decoder: Jason)
  plug(:dispatch)

  # Encodes `body` as JSON and sends it with the given status code.
  defp send_json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, Jason.encode!(body))
  end

  # Ensure the group_id is valid (alphanumeric, underscores, hyphens, max length 64 (arbitrary)).
  defp valid_group_id?(group_id) do
    String.length(group_id) <= 64 and Regex.match?(~r/^[a-zA-Z0-9_-]+$/, group_id)
  end

  # POST /groups/:group_id/floor - obtain the floor for a user (with optional priority).
  post "/groups/:group_id/floor" do
    if not valid_group_id?(group_id) do
      send_json(conn, 400, %{
        message: "Invalid group_id format"
      })
    else
      server = {:via, Registry, {FloorRegistry, group_id}}

      case conn.body_params do
        %{"userId" => user_id} when is_binary(user_id) and user_id != "" ->
          # Only start a process for this group once we know the request is valid,
          # so malformed requests can't spawn processes for arbitrary group_ids.
          FloorControl.FloorServer.ensure_started(group_id)
          priority = Map.get(conn.body_params, "priority", 0)

          if is_integer(priority) do
            case FloorControl.FloorServer.obtain(server, user_id, priority) do
              :ok ->
                send_json(conn, 200, %{
                  message: "Floor obtained by #{user_id} for group #{group_id}"
                })

              {:error, :conflict, holder} ->
                send_json(conn, 409, %{
                  message: "Floor is currently held by #{holder} for group #{group_id}"
                })
            end
          else
            send_json(conn, 400, %{message: "Invalid request: priority must be an integer"})
          end

        _ ->
          send_json(conn, 400, %{message: "Invalid request: userId is required"})
      end
    end
  end

  # GET /groups/:group_id/floor - report the current holder for a group (bonus endpoint).
  get "/groups/:group_id/floor" do
    if not valid_group_id?(group_id) do
      send_json(conn, 400, %{
        message: "Invalid group_id format"
      })
    else
      server = {:via, Registry, {FloorRegistry, group_id}}

      case Registry.lookup(FloorRegistry, group_id) do
        [] ->
          send_json(conn, 200, %{holder: nil, priority: 0})

        [{_pid, _}] ->
          holder_info = FloorControl.FloorServer.get_holder(server)
          send_json(conn, 200, %{holder: holder_info.holder, priority: holder_info.priority})
      end
    end
  end

  get "/groups/:group_id/floor/history" do
    if not valid_group_id?(group_id) do
      send_json(conn, 400, %{
        message: "Invalid group_id format"
      })
    else
      server = {:via, Registry, {FloorRegistry, group_id}}

      case Registry.lookup(FloorRegistry, group_id) do
        [] ->
          send_json(conn, 200, %{history: []})

        [{_pid, _}] ->
          history = FloorControl.FloorServer.get_history(server)
          send_json(conn, 200, %{history: history})
      end
    end
  end

  # DELETE /groups/:group_id/floor/:user_id - release the floor, only if the
  # requesting user currently holds it.
  delete "/groups/:group_id/floor/:user_id" do
    if not valid_group_id?(group_id) do
      send_json(conn, 400, %{
        message: "Invalid group_id format"
      })
    else

      case Registry.lookup(FloorRegistry, group_id) do
        [] ->
          send_json(conn, 403, %{
            message: "User #{user_id} does not hold the floor for group #{group_id}"
          })

        [{_pid, _}] ->
          server = {:via, Registry, {FloorRegistry, group_id}}

          case FloorControl.FloorServer.release(server, user_id) do
            :ok ->
              send_json(conn, 200, %{
                message: "Floor released by #{user_id} for group #{group_id}"
              })

            {:error, :forbidden, _holder} ->
              send_json(conn, 403, %{
                message: "User #{user_id} does not hold the floor for group #{group_id}"
              })
          end
      end
    end
  end

  # Catch-all for any route that doesn't match one of the above.
  match _ do
    send_resp(conn, 404, "Not found")
  end
end
