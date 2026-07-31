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

  test "equal priority does not preempt current holder", %{server: server} do
    assert FloorServer.obtain(server, "john", 5) == :ok
    assert FloorServer.obtain(server, "jane", 5) == {:error, :conflict, "john"}
    assert FloorServer.get_holder(server).holder == "john"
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

  test "two different groups coexist independently" do
    {:ok, pid_a} = FloorServer.ensure_started("group-a-#{System.unique_integer([:positive])}")
    {:ok, pid_b} = FloorServer.ensure_started("group-b-#{System.unique_integer([:positive])}")

    assert pid_a != pid_b
  end

  test "obtain with non-integer priority is always rejected, even on an empty floor", %{
    server: server
  } do
    assert FloorServer.obtain(server, "alice", "not a number") == {:error, :conflict, nil}
  end

  test "same user can renew the floor while holding it", %{server: server} do
    assert FloorServer.obtain(server, "john", 3) == :ok
    assert FloorServer.obtain(server, "john", 3) == :ok

    state = FloorServer.get_holder(server)
    assert state.holder == "john"
    assert state.priority == 3
  end

  describe "floor timeout" do
    # These tests run with a short timeout so they don't wait 30s.
    # More comments in this section are provided for clarity since the timing logic is harder to follow.
    setup do
      Application.put_env(:floor_control, :floor_timeout_ms, 200)
      on_exit(fn -> Application.delete_env(:floor_control, :floor_timeout_ms) end)
      :ok
    end

    test "floor is auto-released after the timeout", %{server: server} do
      assert FloorServer.obtain(server, "john", 0) == :ok
      Process.sleep(300)
      assert FloorServer.get_holder(server).holder == nil
    end

    test "stale timer from a previous grant does not release a later grant", %{server: server} do
      # First grant schedules a timer that will fire at t=200ms.
      assert FloorServer.obtain(server, "john", 0) == :ok
      assert FloorServer.release(server, "john") == :ok

      # Same user re-obtains at ~t=100ms; this grant's own timer fires at ~t=300ms.
      Process.sleep(100)
      assert FloorServer.obtain(server, "john", 0) == :ok

      # At ~t=250ms the first (stale) timer has fired, the new one has not.
      # The floor must still be held - the stale timer must be ignored.
      Process.sleep(150)
      assert FloorServer.get_holder(server).holder == "john"

      # And the grant's own timer still auto-releases it eventually.
      Process.sleep(150)
      assert FloorServer.get_holder(server).holder == nil
    end

    test "renewing the floor resets the timeout", %{server: server} do
      # john's grant schedules a timer for t=200ms, he renews at ~t=100ms.
      assert FloorServer.obtain(server, "john", 0) == :ok
      Process.sleep(100)
      assert FloorServer.obtain(server, "john", 0) == :ok

      # At ~t=250ms the first timer has fired, but john's renewed grant is still active.
      Process.sleep(150)
      assert FloorServer.get_holder(server).holder == "john"

      # And the renewed grant's own timer still auto-releases it eventually.
      Process.sleep(150)
      assert FloorServer.get_holder(server).holder == nil
    end

    test "stale timer from a preempted grant does not release the preemptor", %{server: server} do
      # john's grant schedules a timer for t=200ms, jane preempts at ~t=100ms.
      assert FloorServer.obtain(server, "john", 0) == :ok
      Process.sleep(100)
      assert FloorServer.obtain(server, "jane", 5) == :ok

      # At ~t=250ms john's stale timer has fired - jane must still hold the floor.
      Process.sleep(150)
      assert FloorServer.get_holder(server).holder == "jane"
    end
  end
end
