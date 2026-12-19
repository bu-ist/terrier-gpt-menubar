import Foundation

/// Take one snapshot so the question, answer and JSON always belong to the same turn.
enum ChatPage {
    static let snapshot = """
    (() => {
      const root = document.querySelector('main') || document.body;
      const selection = String(window.getSelection() || '').trim();
      const user = '[data-testid="user-message"], [data-message-author-role="user"], .user-turn';
      const assistant = '[data-testid="assistant-message"], [data-message-author-role="assistant"], .agent-turn';
      const question = Array.from(root.querySelectorAll(user)).at(-1);
      // Older renderers only mark Markdown. Never treat a user's Markdown as a reply.
      const lastReply = selector => Array.from(root.querySelectorAll(selector))
        .filter(node => !node.closest(user)).at(-1);
      const reply = lastReply(assistant) || lastReply('.markdown');
      const followsQuestion = !question || (reply && (question.compareDocumentPosition(reply) & Node.DOCUMENT_POSITION_FOLLOWING));
      const current = followsQuestion ? reply : null;
      const text = current?.innerText.trim() || '';
      const blocks = current ? Array.from(current.querySelectorAll('pre'), p => p.innerText.trim()).filter(Boolean) : [];
      return JSON.stringify({
        selection, blocks, text,
        lastUserMessage: selection ? null : question?.innerText.trim()
      });
    })()
    """
}
