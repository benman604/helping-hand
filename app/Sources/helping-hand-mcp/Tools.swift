import MCP

/// What Claude is told about each tool.
enum Tools {
    static let look = Tool(
        name: "look_at_screen",
        description: """
            Takes a fresh screenshot of the window or screen the user is sharing. \
            The first time, it asks the user to let you in and pick what to share, and waits for their answer. \
            Call it again after the user does something, since earlier images go out of date. \
            If something is small or crowded, pass `image` and `area` to get that area enlarged.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "image": ["type": "integer", "description": "With `area`: the number of the image it is measured in."],
                "area": corners("What to enlarge"),
            ],
            "additionalProperties": false,
        ],
        title: "Look at screen",
        annotations: [.readOnly(true), .openWorld(false)]
    )

    static let draw = Tool(
        name: "draw_on_screen",
        description: """
            Draws boxes, arrows, lines and curves on top of the shared window, to show the user where something is, \
            or what a path or outline should look like. \
            Look at the screen first. It returns a close-up of the result to check. \
            New drawings replace earlier ones unless `keep` is true.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "image": ["type": "integer", "description": "The number of the image you are taking positions from."],
                "shapes": ["type": "array", "minItems": 1, "items": shape],
                "keep": ["type": "boolean", "description": "Add to the earlier drawings instead of replacing them."],
            ],
            "required": ["image", "shapes"],
            "additionalProperties": false,
        ],
        title: "Draw on screen",
        annotations: [.readOnly(false), .destructive(false), .openWorld(false)]
    )

    static let begin = Tool(
        name: "begin_guidance",
        description: """
            Opens a small floating step guide, to lead the user through a task one step at a time. \
            Use it when they want help with something that takes several steps on changing screens. \
            If everything is visible right now, just draw instead. \
            Look at the screen first. After this, call wait_for_user for each step.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "title": ["type": "string", "description": "The goal in a few words, such as \"Make a sunset sky\"."],
                "plan": steps("""
                    All the steps you expect, in brief, such as "Open the Lighting window". \
                    The user sees the next one while you check the last. You can change them later.
                    """),
            ],
            "required": ["title", "plan"],
            "additionalProperties": false,
        ],
        title: "Begin guidance",
        annotations: [.readOnly(false), .destructive(false), .openWorld(false)]
    )

    static let wait = Tool(
        name: "wait_for_user",
        description: """
            Shows the user one step in the step guide, and waits until they did it or write something. \
            It returns a new image of the screen: check that the step worked, then send the next one or a correction. \
            The user can write in the step guide at any time, to ask something or to change the step or the goal. \
            Treat that like a message in the chat, but answer it here with `reply`. \
            A step is one action, or a few small related ones, and has to fit what is on the screen now. \
            The user reads the step guide, not the chat, so put everything they need in there. \
            If it returns while they are still working, call it without arguments to keep waiting. \
            When the goal is reached, call end_guidance.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "instruction": ["type": "string", "description": """
                    What to do, in one to three short sentences with exact names and values. \
                    You can add briefly what it is for. Write each action you draw a shape for as a link to the `step` of that shape: \
                    "[Open Materials](1), then make it bumpy by [setting Height to Noise](2)." The user sees them numbered and underlined, \
                    and pointing at one highlights its shape. Number them in the order to do them. \
                    Put other names and values in **bold**.
                    """],
                "reply": ["type": "string", "description": """
                    Your answer to what the user wrote, in one or two short sentences. It is shown above the step. \
                    Without an `instruction`, the current step stays as it is.
                    """],
                "correction": ["type": "boolean","description": "True if the last step didn't work and this is what to do instead."],
                "remaining": steps("The steps after this one, in brief. Only needed if the plan changed."),
                "image": ["type": "integer", "description": "With `shapes`: the number of the image they are measured in."],
                "shapes": [
                    "type": "array", "items": shape,
                    "description": """
                        What to draw for this step, as in draw_on_screen. Show where to act whenever it is visible, \
                        with a `step` and a `note` for each action.
                        """,
                ],
            ],
            "additionalProperties": false,
        ],
        title: "Wait for user",
        annotations: [.readOnly(false), .destructive(false), .openWorld(false)]
    )

    static let end = Tool(
        name: "end_guidance",
        description: """
            Finishes the step guide and clears your drawings. \
            Call it as soon as you see that the goal is reached, or if the user wants to do something else.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "message": ["type": "string", "description": "A short closing line for the user, such as \"Your sunset is ready!\"."],
            ],
            "additionalProperties": false,
        ],
        title: "End guidance",
        annotations: [.readOnly(false), .destructive(false), .openWorld(false)]
    )

    private static func steps(_ what: String) -> Value {
        ["type": "array", "items": ["type": "string"], "description": .string(what)]
    }

    private static let shape: Value = [
        "type": "object",
        "properties": [
            "kind": ["type": "string", "enum": ["box", "arrow", "line", "curve"], "description": """
                A box goes around the target, an arrow points at it. \
                A line goes straight from point to point, a curve goes smoothly through all of them.
                """],
            "at": corners("For a box or arrow: the target"),
            "points": [
                "type": "array", "minItems": 2,
                "items": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2],
                "description": "For a line or curve: the points it goes through in order, each as [x, y] in pixels of the image. End on the first point to close it.",
            ],
            "note": ["type": "string", "description": """
                Its label: a word or short phrase that says what to do there, clear without reading anything else, \
                such as "Open Materials", "Set to 1.5" or "Drop it here". If there is nothing to do, say what it is. \
                Don't put a number in front, that is what `step` is for.
                """],
            "step": ["type": "integer", "minimum": 1, "maximum": 50, "description": """
                Only for wait_for_user: the number of the action in `instruction` it belongs to. Shown in front of the note. \
                Shapes for the same action share it, such as what to drag and where to.
                """],
            "color": ["type": "string", "enum": ["pink", "purple"], "description": """
                Pink by default. Use purple only to tell a second thing apart from the first, such as two melodies.
                """],
            "dashed": ["type": "boolean", "description": """
                Dashed means it isn't there yet, such as a note to add or where to move something. \
                Leave it out when marking what is already on screen.
                """],
        ],
        "required": ["kind"],
        "additionalProperties": false,
    ]

    private static func corners(_ what: String) -> Value {
        [
            "type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4,
            "description": .string("\(what), as [left, top, right, bottom] in pixels of the image."),
        ]
    }
}
