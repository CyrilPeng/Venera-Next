// Unreleased optional comment API: use the corresponding commit test build.
// This is an in-memory protocol example, not a real source or remote service.
// Returned comments are detached from stored records. Refreshing after a write
// demonstrates the stored state; a real source must persist it on its server.
class CommentCapabilitiesExample extends ComicSource {
    name = "Comment capabilities example";
    key = "comment_capabilities_example";
    version = "1.0.0";
    minAppVersion = "1.20.0";
    url = "";

    _nextId = 3;
    _records = [
        {id: "demo-1", comicId: "book", scope: "comic", subId: null,
            replyTo: null, mine: false, text: "An initially hidden comment.", spoiler: true},
        {id: "demo-2", comicId: "book", scope: "chapter", subId: "chapter-1",
            replyTo: null, mine: true, text: "My chapter comment.", spoiler: false}
    ];

    search = {
        optionList: [],
        load: async (_keyword, _options, _page) => ({
            comics: [new Comic({id: "book", title: "Comment demo",
                cover: "https://example.invalid/cover.png"})],
            maxPage: 1
        })
    };

    _comment(record) {
        return new Comment({
            id: record.id,
            userName: record.mine ? "Demo author" : "Another reader",
            content: record.spoiler ? [{type: "spoiler", children: [
                {type: "text", text: record.text}
            ]}] : [{type: "text", text: record.text}],
            replyCount: this._records.filter(item => item.replyTo === record.id).length,
            actions: record.mine ? [{id: "delete", label: "Delete my comment",
                confirmation: "Delete this comment?"}] : record.reported ? [] : [
                {id: "report", label: "Report this comment"}
            ]
        });
    }

    _read(comicId, scope, subId, page, replyTo) {
        return {comments: page === 1 ? this._records.filter(record =>
            record.comicId === comicId && record.scope === scope &&
            record.subId === subId && record.replyTo === replyTo
        ).map(record => this._comment(record)) : [], maxPage: 1};
    }

    _send(comicId, scope, subId, content, replyTo, options) {
        // A real source maps options?.spoiler to the site's independent field.
        // Text stays literal; no markup convention or spoiler inference.
        this._records.push({id: "demo-" + this._nextId++, comicId, scope, subId,
            replyTo, text: content, spoiler: options?.spoiler === true, mine: true});
    }

    _act(comicId, scope, subId, commentId, actionId) {
        const record = this._records.find(item => item.id === commentId &&
            item.comicId === comicId && item.scope === scope && item.subId === subId);
        if (!record) throw new Error("Comment no longer exists");
        // Both action visibility and server-side permission checks belong to
        // the source. The App treats the action ID as an opaque identifier.
        if (actionId === "delete" && record.mine) {
            this._records = this._records.filter(item => item !== record);
            return {remove: true, message: "Comment deleted in the demo"};
        }
        if (actionId === "report" && !record.mine && !record.reported) {
            record.reported = true;
            return {comment: this._comment(record), message: "Report recorded in the demo"};
        }
        throw new Error("Action unavailable for this comment");
    }

    comic = {
        loadInfo: async _id => new ComicDetails({
            title: "Comment demo", cover: "https://example.invalid/cover.png", tags: {},
            chapters: [{id: "chapter-1", title: "Chapter comments"}]
        }),
        loadEp: async (_comicId, _epId) => ({images: ["https://example.invalid/page.png"]}),
        commentOptions: {spoiler: {
            label: "Post collapsed", collapsedLabel: "Expand comment", expandedLabel: "Collapse comment"
        }},
        loadComments: async (id, subId, page, replyTo) => this._read(id, "comic", subId, page, replyTo),
        loadChapterComments: async (id, epId, page, replyTo) => this._read(id, "chapter", epId, page, replyTo),
        sendComment: async (id, subId, content, replyTo, options) => this._send(id, "comic", subId, content, replyTo, options),
        sendChapterComment: async (id, epId, content, replyTo, options) => this._send(id, "chapter", epId, content, replyTo, options),
        performCommentAction: async (id, subId, commentId, actionId) => this._act(id, "comic", subId, commentId, actionId),
        performChapterCommentAction: async (id, epId, commentId, actionId) => this._act(id, "chapter", epId, commentId, actionId)
    };
}
