/*
 * A Timer node: an `fl.timer.Timer`, made where the node sits in a
 * function or among a window's widgets. It has no place on the canvas.
 * `instanceName` is its variable's name ("" for an anonymous one),
 * `callback` the code run at every tick, and `interval` the seconds
 * between ticks as written in the `.fl` file (`interval {0.5}`): more
 * than 0 starts the timer when it is made, 0 leaves it stopped.
 */
module fluid.timer_node;

import fluid.node;
import fluid.project_reader : Reader;

class TimerNode : Node
{
    /// The seconds between two ticks, as written in the project.
    string interval = "1";

    override bool readProperty(Reader r, string name)
    {
        if (name == "interval")
        {
            interval = r.readValue();
            return true;
        }
        return super.readProperty(r, name);
    }
}
