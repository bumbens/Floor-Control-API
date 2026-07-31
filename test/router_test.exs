defmodule FloorControl.RouterTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  alias FloorControl.Router

  defp call_router(method, path, body) do
    conn(method, path, Jason.encode!(body))
    |> put_req_header("content-type", "application/json")
    |> Router.call(Router.init([]))
  end

  defp call_router(method, path) do
    conn(method, path)
    |> put_req_header("content-type", "application/json")
    |> Router.call(Router.init([]))
  end

  test "POST obtains the floor for a new group" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    conn = call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice"})

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "Floor obtained by alice"
  end

  test "POST without userId returns 400" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    conn = call_router(:post, "/groups/#{group_id}/floor")

    assert conn.status == 400
  end

  test "POST with non-integer priority returns 400" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    conn =
      call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice", "priority" => "high"})

    assert conn.status == 400
  end

  test "GET returns the current holder for a group" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # obtain the floor for a user
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice"})

    # get the current holder
    conn = call_router(:get, "/groups/#{group_id}/floor")

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["holder"] == "alice"
  end

  test "GET returns 200 with nil holder for a group with no floor server" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    conn = call_router(:get, "/groups/#{group_id}/floor")

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["holder"] == nil
  end

  test "DELETE releases the floor for a user" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # obtain the floor for a user
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice"})

    # release the floor for the same user
    conn = call_router(:delete, "/groups/#{group_id}/floor/alice")

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "Floor released by alice"
  end

  test "DELETE returns 403 if a different user tries to release the floor" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # obtain the floor for a user
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice"})

    # attempt to release the floor for a different user
    conn = call_router(:delete, "/groups/#{group_id}/floor/bob")

    assert conn.status == 403
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "User bob does not hold the floor"
  end

  test "DELETE returns 403 if no one holds the floor" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # attempt to release the floor for a user when no one holds it
    conn = call_router(:delete, "/groups/#{group_id}/floor/alice")

    assert conn.status == 403
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "User alice does not hold the floor"
  end

  test "GET returns 400 for invalid group_id format" do
    conn = call_router(:get, "/groups/invalid@group!id/floor")

    assert conn.status == 400
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "Invalid group_id format"
  end

  test "POST returns 409 if a user tries to obtain the floor when it's already held" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # obtain the floor for a user with higher priority
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice", "priority" => 5})

    # attempt to obtain the floor for another user with lower priority
    conn = call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "bob", "priority" => 3})

    assert conn.status == 409
    body = Jason.decode!(conn.resp_body)
    assert body["message"] =~ "Floor is currently held by alice"
  end

  test "POST returns 409 when priority equals current holder's" do
    group_id = "http-test-#{System.unique_integer([:positive])}"
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice", "priority" => 5})

    conn =
      call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "bob", "priority" => 5})

    assert conn.status == 409
    assert Jason.decode!(conn.resp_body)["message"] =~ "Floor is currently held by alice"
  end

  test "POST returns 404 for unrecognized route" do
    conn = call_router(:post, "/groups/somegroup/unknownroute", %{"userId" => "alice"})

    assert conn.status == 404
  end

  test "GET history returns the history of floor holders for a group" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    # obtain and release the floor for two users
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice"})
    call_router(:delete, "/groups/#{group_id}/floor/alice")
    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "bob"})
    call_router(:delete, "/groups/#{group_id}/floor/bob")

    # get the history of floor holders
    conn = call_router(:get, "/groups/#{group_id}/floor/history")

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert length(body["history"]) == 2
    assert Enum.at(body["history"], 0)["user_id"] == "bob"
    assert Enum.at(body["history"], 1)["user_id"] == "alice"
  end

  test "two groups hold independent floor state" do
    group_a = "http-test-a-#{System.unique_integer([:positive])}"
    group_b = "http-test-b-#{System.unique_integer([:positive])}"

    assert call_router(:post, "/groups/#{group_a}/floor", %{"userId" => "alice"}).status == 200
    assert call_router(:post, "/groups/#{group_b}/floor", %{"userId" => "bob"}).status == 200

    holder_a = Jason.decode!(call_router(:get, "/groups/#{group_a}/floor").resp_body)
    holder_b = Jason.decode!(call_router(:get, "/groups/#{group_b}/floor").resp_body)

    assert holder_a["holder"] == "alice"
    assert holder_b["holder"] == "bob"
  end

  test "POST preempts current holder when priority is higher" do
    group_id = "http-test-#{System.unique_integer([:positive])}"

    call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "alice", "priority" => 3})

    conn =
      call_router(:post, "/groups/#{group_id}/floor", %{"userId" => "bob", "priority" => 5})

    assert conn.status == 200

    body = Jason.decode!(call_router(:get, "/groups/#{group_id}/floor").resp_body)
    assert body["holder"] == "bob"
    assert body["priority"] == 5
  end
end
