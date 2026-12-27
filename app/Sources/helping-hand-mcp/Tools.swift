import MCP

/// What Claude is told about each tool.
enum Tools {
    static let look = Tool(
        name: "look_at_screen",
        description: """
            Takes a fresh screenshot of the window or screen the user is sharing. \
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
            "note": ["type": "string", "description": "A few words shown next to it, such as \"Click here\"."],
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
