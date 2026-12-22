// Safari runs this in the shared page: the page as the user sees it, or only the text they selected.
var SharedPage = function () {};

SharedPage.prototype = {
    run: function (parameters) {
        var selection = String(window.getSelection() || "").trim();
        var page = document.body ? document.body.innerText : "";
        parameters.completionFunction({
            url: document.URL,
            text: (selection.length >= 400 ? selection : page).slice(0, 50000)
        });
    }
};

var ExtensionPreprocessingJS = new SharedPage();
