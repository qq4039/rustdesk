// Shared state between the virtual-key overlay and the canvas touch layer.
//
// When the user holds the virtual mouse-icon key, this flag is set. A tap on
// the remote canvas while the flag is set is translated into a right mouse
// button click instead of the normal left click.

/// True while the virtual "mouse icon" key is physically held down.
bool vkRightClickModifierHeld = false;
