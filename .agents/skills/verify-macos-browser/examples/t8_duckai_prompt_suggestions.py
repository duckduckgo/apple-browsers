"""With an image attached in the address bar's Duck.ai mode, four image chips show under the input; clicking one fills the input and hides the chips; with Create Image on and no attachment, four create chips show."""
FLAGS = {"aiChatPromptSuggestions": True}
LIVE = []   # the fixture page and Duck.ai's native input only; nothing is sent to duck.ai
AUTOMATION = True    # for navigate() and url()

IMAGE_CHIPS = ["Remove the background", "Clean up image", "Describe this image", "Turn into a sketch"]
CREATE_CHIPS = ["Make a birthday card", "Design a sticker", "Create a comic", "Design your space"]
TEXT = "AIChatOmnibarTextContainerViewController.textView"


def run(mac):
    def chips(labels):
        # each chip is an AXButton plus a static text of the same label: count the buttons
        return [l for l in labels if any(line.lstrip().startswith("AXButton") for line in mac.find(l))]

    token = mac.token("t8")
    mac.navigate(mac.fixture_url(token))   # setup: puts an image in ~/Downloads, the file picker's source
    mac.eventually("the fixture page shows its download link", lambda: mac.find("download image link"))
    mac.click("download image link")
    mac.eventually("the download is saved", lambda: mac.find("Downloads"), timeout=10)

    mac.key("cmd+t")
    mac.key("shift+return")   # the new tab's address bar to Duck.ai mode, Search / Duck.ai toggle
    mac.eventually("the Duck.ai input shows", lambda: mac.find(TEXT))
    mac.eventually("no chips without an attachment", lambda: not chips(IMAGE_CHIPS + CREATE_CHIPS))

    # suggestions-image: attach the image through the Attach button and the file picker
    mac.click("Attach 16")   # a tool button with no id: its icon is the only handle
    mac.click("attachMenuImageOrFileClicked")   # "Add Images or PDFs"
    mac.eventually("the file picker opened", lambda: mac.find("open-panel"))
    mac.key("cmd+shift+g")
    mac.type(f"~/Downloads/verify-{token}.png")
    mac.key("return")   # go to the folder
    mac.key("return")   # Open
    mac.eventually("the image chips show", lambda: chips(IMAGE_CHIPS) == IMAGE_CHIPS, timeout=15)
    mac.shot("image-chips")

    # suggestions-click-fills: the chip's text lands in the input and the chips go
    mac.click("Describe this image", nth=0)
    mac.eventually("the input holds the chip's text", lambda: any('value="Describe this image"' in l for l in mac.find(TEXT)))
    mac.eventually("the chips hide once there is text", lambda: not chips(IMAGE_CHIPS))
    mac.shot("filled")

    # suggestions-clear-restores: clearing the input shows them again
    mac.key("cmd+a")
    mac.key("delete")
    mac.eventually("the chips return when the input is empty", lambda: chips(IMAGE_CHIPS) == IMAGE_CHIPS)

    # suggestions-create-image: no attachment, Create Image on
    mac.click("Remove", nth=0)
    mac.eventually("the image chips go with the attachment", lambda: not chips(IMAGE_CHIPS))
    mac.click("Options 16")   # the Tools menu
    mac.click("toolsMenuCreateImageClicked")
    mac.eventually("the create chips show", lambda: chips(CREATE_CHIPS) == CREATE_CHIPS)
    mac.click("Create a comic", nth=0)
    mac.eventually("the template fills the input", lambda: any("Create a comic strip of" in l for l in mac.find(TEXT)))
    mac.shot("create-chip-filled")   # the bracketed part is selected; AX doesn't expose a selection, so look
