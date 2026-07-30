defmodule FloorControl.FloorServer do
  use GenServer

  def start_link(name) do
    GenServer.start_link(__MODULE__, nil, name: name)
  end

  def ensure_started(group_id) do
    case Registry.lookup(FloorRegistry, group_id) do
      [] ->
        {:ok, pid} = DynamicSupervisor.start_child(FloorSupervisor, {__MODULE__, {:via, Registry, {FloorRegistry, group_id}}})
        {:ok, pid}
      [{pid, _}] ->
        {:ok, pid}
      end
  end

  def obtain(server, user_id, priority) do
    GenServer.call(server, {:obtain, user_id, priority})
  end

  def release(server, user_id) do
    GenServer.call(server, {:release, user_id})
  end

  def get_holder(server) do
    GenServer.call(server, :get_holder)
  end

  #

  @impl true
  def init(_) do
    {:ok, %{holder: nil, priority: 0}}
  end

  @impl true
  def handle_call({:obtain, user_id, priority}, _from, %{holder: nil}) do
    new_state = %{holder: user_id, priority: priority}
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:obtain, user_id, priority}, _from, %{priority: current}) when priority > current do
    new_state = %{holder: user_id, priority: priority}
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:obtain, _user_id, _priority}, _from, state) do
    {:reply, {:error, :conflict, state.holder}, state}
  end

  @impl true
  def handle_call({:release, user_id}, _from, %{holder: user_id}) do
    new_state = %{holder: nil, priority: 0}
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:release, _user_id}, _from, state) do
    {:reply, {:error, :forbidden, state.holder}, state}
  end

  @impl true
  def handle_call(:get_holder, _from, state) do
    {:reply, state, state}
  end
end
