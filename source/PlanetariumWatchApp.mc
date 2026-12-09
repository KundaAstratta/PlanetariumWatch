import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class PlanetariumWatchApp extends Application.AppBase {

    private var _view as PlanetariumWatchView or Null = null;

    function initialize() {
        AppBase.initialize();
    }

    // onStart() is called on application start up
    function onStart(state as Dictionary?) as Void {
    }

    // onStop() is called when your application is exiting
    function onStop(state as Dictionary?) as Void {
    }

    // Return the initial view of your application here
    function getInitialView() as [Views] or [Views, InputDelegates] {
        var view = new PlanetariumWatchView();
        _view = view;
        return [ view ];
    }

    //! Réglages modifiés depuis Garmin Connect : la vue relit ses propriétés.
    function onSettingsChanged() as Void {
        var view = _view;
        if (view != null) {
            view.loadSettings();
        }
        WatchUi.requestUpdate();
    }

}

function getApp() as PlanetariumWatchApp {
    return Application.getApp() as PlanetariumWatchApp;
}
