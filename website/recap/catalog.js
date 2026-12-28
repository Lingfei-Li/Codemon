// Public definitions only. Award counts stay in the offline recap.
const groups = ['Consistency','Timing','Sessions','Tools','Habits'];
const ranks = ['Starter','Skilled','Expert'];
const tiers = ['Bronze','Silver','Gold'];
// Name, unit counted, challenge level, three thresholds, 5×5 pixel motif.
const badges = [
  ['Check In','Active days',0,[3,12,24],'00/01/12/0c/04'],
  ['On a Roll','Consecutive active days',1,[4,10,21],'04/06/1f/0c/04'],
  ['Week by Week','Weeks with at least three active days',1,[1,3,5],'1f/00/1f/00/1f'],
  ['Full Calendar','Different days of the week with activity',0,[3,5,7],'0a/1f/11/15/1f'],
  ['Clockwork','Days active in the same hour of the day',2,[7,15,25],'0e/15/17/11/0e'],
  ['Five for Five','Weeks active every Monday through Friday',2,[1,2,4],'15/15/1f/0e/04'],
  ['First Light','Days active from 5 to 9 AM',0,[1,5,12],'04/15/0e/1f/00'],
  ['Morning Shift','Days active from 9 AM to noon',0,[2,8,18],'04/0e/1f/0e/04'],
  ['Lunch Club','Days active from noon to 2 PM',0,[2,7,16],'0a/00/1f/0e/04'],
  ['Afternoon Sun','Days active from 2 to 6 PM',1,[4,10,20],'15/0e/1f/0e/15'],
  ['Sunset','Days active from 6 to 8 PM',1,[3,8,16],'00/0e/1f/00/1f'],
  ['Evening Star','Days active from 8 PM to midnight',1,[3,10,20],'04/1f/0e/1b/11'],
  ['Quick Fix','Sessions lasting 2 to 10 minutes',0,[3,15,40],'06/0c/1f/06/0c'],
  ['In the Zone','Sessions lasting at least 30 minutes',1,[3,12,30],'0e/11/15/11/0e'],
  ['Long Form','Days with a session of at least 60 minutes',2,[3,10,20],'1f/0a/04/0a/1f'],
  ['Second Wind','Days with at least two session starts',0,[2,8,18],'0a/15/0a/15/0a'],
  ['Intermission','Days with a break of 1–3 hours between sessions',1,[2,7,15],'00/1b/1b/1b/00'],
  ['Trilogy','Days with three sessions of at least 20 minutes each',2,[2,6,14],'04/04/15/15/1f'],
  ['Local Loop','Days with local Codex activity',0,[2,10,22],'1f/11/1f/04/0e'],
  ['Remote Control','Days with remote Mac activity',1,[2,6,15],'1c/14/1f/05/07'],
  ['Cloud Hopper','Days with Codex Cloud turns',1,[2,6,14],'00/0e/1b/11/1f'],
  ['Liftoff','Days with Antigravity activity',0,[1,6,15],'04/0e/0e/1f/0a'],
  ['Two Desks','Days using both local and remote Codex',2,[3,8,16],'1b/1b/00/0a/1f'],
  ['Relay','Days with three or more activity sources',2,[2,6,12],'10/18/1c/1e/1f'],
  ['Back Again','Returns after at least one inactive calendar day',0,[1,3,6],'04/08/1f/09/06'],
  ['Bookends','Days with activity before noon and after 6 PM',1,[3,9,18],'11/11/15/11/11'],
  ['Duet','Days with at least two different coding agents',1,[2,8,18],'0f/09/09/1b/1b'],
  ['Crossroads','Clock hours with activity from two different agents',2,[4,15,40],'11/0a/04/0a/11'],
  ['One Track','Days with at least 10 inputs, all from one agent',1,[3,10,20],'04/0e/15/04/04'],
  ['Steady Start','Days with the first input in the same clock hour',2,[4,9,16],'0e/04/1f/04/0e']
];
function medal(index, tier) {
  const [edge,fill] = [['#74738b','#dedce6'],['#96492e','#ffb081'],['#4a5686','#d9e5ff'],['#ad5d13','#ffdb62']][tier];
  const pixels = badges[index][4].split('/').map((line,y) =>
    [...Array(5)].map((_,x) => (parseInt(line,16)&(16>>x)) ? 'M'+(x+5)+' '+(y+4)+'h1v1h-1z' : '').join('')
  ).join('');
  return `<svg viewBox="0 0 15 18" aria-hidden="true" shape-rendering="crispEdges">
    <path fill="#392e64" d="M3 10h9v8l-4.5-2L3 18z"/><path fill="#a796fe" d="M4 10h7v6l-3.5-2L4 16z"/>
    <path fill="${edge}" d="M4 0h7v1h2v2h1v7h-1v2h-2v1H4v-1H2v-2H1V3h1V1h2z"/>
    <path fill="${fill}" d="M4 1h7v1h1v1h1v7h-1v1h-1v1H4v-1H3v-1H2V3h1V2h1z"/>
    <path fill="#fff9" d="M4 2h6v1H4zM3 3h1v3H3z"/><path fill="#312548" d="${pixels}"/></svg>`;
}
const profiles=[
 ['Night Owl','At least 35% of interactions arrive from 8 PM to midnight.'],
 ['Early Bird','At least 30% arrive from 5 to 9 AM.'],
 ['Midnight Coder','At least 25% arrive between midnight and 5 AM.'],
 ['Morning Maker','At least 40% arrive from 9 AM to noon.'],
 ['Lunch Breaker','At least 35% arrive between noon and 2 PM.'],
 ['Afternoon Builder','At least 45% arrive from 2 to 6 PM.'],
 ['Twilight Coder','At least 35% arrive from 6 to 8 PM.'],
 ['Weekend Warrior','Weekends account for most interactions over at least seven days.'],
 ['Regular','Active on every day of a range of at least seven days.'],
 ['Deep Diver','One project gets at least 80% of interactions.'],
 ['Explorer','Four projects each get at least 15% of interactions.'],
 ['Specialist','One coding agent receives at least 85% of interactions.'],
 ['Conductor','Three agents each receive at least 25% of interactions.'],
 ['Sprinter','At least half of all interactions fall on one of several active days.'],
 ['Marathoner','An activity session lasts at least four hours.'],
 ['All-Rounder','No earlier rule matches your activity.']
];
