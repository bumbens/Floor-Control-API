defmodule FloorControlTest do
  use ExUnit.Case

  alias FloorControl.FloorServer

  setup do
    group_id = "test-group-#{System.unique_integer([:positive])}"
    {:ok, _pid} = FloorServer.ensure_started(group_id)
    server = {:via, Registry, {FloorRegistry, group_id}}
    %{server: server}
  end

  test "requesting and releasing the floor", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.release(server, "john") == :ok
  end

  test "priority conflict", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.obtain(server, "jane", 2) == {:error, :conflict, "john"}
  end

  test "preempting the floor with higher priority", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.obtain(server, "jane", 4) == :ok
    state = FloorServer.get_holder(server)
    assert state.holder == "jane"
  end

  test "getting the current holder", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    state = FloorServer.get_holder(server)
    assert state.holder == "john"
    assert state.priority == 3
  end

  test "release the floor when no one holds it", %{server: server} do
    assert FloorServer.release(server, "john") == {:error, :forbidden, nil}
  end

  test "release the floor when someone else holds it", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.release(server, "jane") == {:error, :forbidden, "john"}
  end

  test "get history of floor holders", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.release(server, "john") == :ok
    assert FloorServer.obtain(server, "jane", 4) == :ok
    assert FloorServer.release(server, "jane") == :ok

    history = FloorServer.get_history(server)
    assert length(history) == 2
    assert Enum.at(history, 0).user_id == "jane"
    assert Enum.at(history, 1).user_id == "john"
  end

  test "obtain with non-integer priority is always rejected, even on an empty floor", %{
    server: server
  } do
    assert FloorServer.obtain(server, "alice", "not a number") == {:error, :conflict, nil}
  end
end
