// Runs inside Safari when someone shares a web page to Evenfold.
// It hands the page's title and readable text to the Share Extension,
// so Evenfold can fold the article itself, not just its link.
var GetPageText = function() {};

GetPageText.prototype = {
    run: function(arguments) {
        // Prefer the main article if the page marks one; otherwise use the whole page.
        var article = document.querySelector("article") || document.body;
        arguments.completionFunction({
            "title": document.title,
            "text": article ? article.innerText.substring(0, 5000) : ""
        });
    }
};

// Safari looks for this exact name.
var ExtensionPreprocessingJS = new GetPageText;
