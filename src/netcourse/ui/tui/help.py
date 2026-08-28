"""Key map. One screen, so nothing has to be memorised."""

from __future__ import annotations

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import VerticalScroll
from textual.screen import ModalScreen
from textual.widgets import Footer, Static

HELP = """
If you are ever stuck: press escape. Twice if the first press only frees
the keyboard. It works on every screen.

everywhere
  ?            this help
  q            back one screen, or quit from the home screen
  shift+Q      quit now, tearing any running lab down

today
  enter        do the thing on the CONTINUE line
  o            open the highlighted module
  m            the module list
  r            drill the queue
  s            stats

lesson
  j k          scroll
  space        page down
  p            go straight to the questions

practice and drill
  enter        submit, then enter again for the next item
  h            next hint            costs score, see the meter line
  a            reveal the solution  scores zero, gated
  e            why this answer is right
  r            retry the same item with fresh values
  s            skip
  escape       the way out. once frees the letter keys, again goes back
  ctrl+b       go back immediately, even while typing
  i            go back into the text field
  ctrl+g       hint, without leaving the text field
  ctrl+o       reveal the solution, without leaving the text field

  hint 3 and the solution open only after you have typed one line saying what
  you tried, and after a 10 second think timer. The meter line names whichever
  of the two is still missing, and counts the timer down.

lab
  enter        drop into a shell on the current node, verify on return
  v            verify now
  h            next hint
  n            switch node
  x            reset the topology
  shift+X      abandon, tearing the topology down
  shift+A      reveal the whole solution

multiple choice
  up down      move
  enter        pick and submit

ordering questions
  type the step keys in order, space or comma separated, then enter
"""


class HelpScreen(ModalScreen):
    BINDINGS = [
        Binding("escape,q,question_mark", "dismiss_help", "close"),
    ]

    def compose(self) -> ComposeResult:
        with VerticalScroll(id="body"):
            yield Static(HELP.strip("\n"), classes="help-body", markup=False)
        yield Footer()

    def action_dismiss_help(self) -> None:
        self.dismiss(None)
