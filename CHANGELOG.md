== Unreleased

* The CSV export of an issue list leaves out the hidden fields per issue, by the
  role in the issue's project, like the list itself, its PDF and its Atom feed;
  the total estimated time and estimated remaining time columns included
* Totals of the estimated and estimated remaining time in an issue list and its
  PDF, and the total estimated time of an issue with subtasks, count only issues
  in projects where estimated time is not hidden
* The spent time list, its CSV export and its report leave out the category and
  the target version of an issue where they are hidden
* The activity page, its Atom feed and the search results leave out a hidden
  description; the search uses the description only where it is not hidden
* A filter or a group on a hidden field in an issue list, and a filter on it in
  the spent time list, treats the issues it is hidden for like Redmine treats a
  custom field that is not visible: a group leaves them out, a filter only
  returns them for "is not"
* Sorting by a hidden field in both lists treats those issues as issues without a
  value
* Quoting an issue is refused where its description is hidden, and so is the diff
  of the change of a hidden field; quoting a note stays possible
* The issue report of a project (and its details and CSV) does not count issues by
  a hidden field, and leaves out the issues of subprojects where it is hidden
* With redmine_itil_priority installed, impact and urgency are hidden together
  with the priority that follows from them
* With redmine_agile installed, its boards, version planning, charts, sprint API
  and issue history pages treat a hidden field like the issue list does
* The same for the sprint pages, the charts over sprints, the list of sprints and
  the issue timeline of redmine_agile 2.0
* A version shared between projects follows the roles in the project of each
  issue: the roadmap, the version page with its totals, progress, "Issues by" and
  text export, and the version API leave out the hidden fields, and the issues
  whose target version is hidden
* The priority, assignee and date styles of an issue, its assignee and target
  version in the gantt chart, and the number of assigned issues on the page of a
  user follow the hidden fields
* The hidden fields of a user are decided once per project in a request, instead
  of once per issue

== 1.2.0 2026-10-06

* Redmine 7 (Rails 8.1) support; still runs on Redmine 5.1
* Hide the estimated remaining time column and total, and the estimated and
  remaining time on the version page and in the version API
* Leave hidden fields out of REST API responses (issue show, list, create)
  and Redmine 7 webhook payloads; the getter wrappers had not been active
  since 1.1.0
* Leave a hidden description out of the issue page, PDF and Atom feed, and
  hidden fields out of issue mail headers and body
* Compute the hidden fields again when an issue changes project
* Issue#reload accepts its arguments again (issue.lock!)

== 1.1.0 2023-08-07

* Author: Jan Catrysse
* Resolved issue: `SystemStackError (stack level too deep)`  
    Converted all methods to use `alias_method`  
* Removal of `setup` method
* Renamed `History.txt` to `CHANGELOG.md`

== 1.0.1 2016-03-12

* fixes issue with hiding assigned_to

== 1.0.0 2015-11-06

* Initial release
