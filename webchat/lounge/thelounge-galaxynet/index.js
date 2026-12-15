"use strict";
// Loaded by The Lounge at start (webchat/entrypoint.sh puts it in
// $THELOUNGE_HOME/packages). Adds galaxynet.css on top of every theme. The
// package is also a theme, auto.css (light or dark, as the device is set).
module.exports = {
	onServerStart(api) {
		api.Stylesheets.addFile("galaxynet.css");
	},
};
