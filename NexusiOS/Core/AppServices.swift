import Foundation

/// Every module's data service in one place, built once at launch. `sample()`
/// runs the app on labeled sample data; `live(client:myEmail:)` points every
/// module at the Nexus backend once Microsoft sign-in supplies a token.
@Observable
final class AppServices {
    let myEmail: String
    let isSample: Bool
    let workday: any WorkdayService
    let team: any TeamService
    let tasks: any TaskService
    let tickets: any TicketService
    let help: any HelpService

    init(myEmail: String, isSample: Bool, workday: any WorkdayService, team: any TeamService,
         tasks: any TaskService, tickets: any TicketService, help: any HelpService) {
        self.myEmail = myEmail
        self.isSample = isSample
        self.workday = workday
        self.team = team
        self.tasks = tasks
        self.tickets = tickets
        self.help = help
    }

    static func sample() -> AppServices {
        let tasks = SampleTaskService()
        let tickets = SampleTicketService()
        tickets.makeTask = { try await tasks.createTask($0) }
        return AppServices(myEmail: tasks.myEmail, isSample: true,
                           workday: SampleWorkdayService(), team: SampleTeamService(),
                           tasks: tasks, tickets: tickets, help: SampleHelpService())
    }

    static func live(client: NexusAPIClient, myEmail: String) -> AppServices {
        AppServices(myEmail: myEmail, isSample: false,
                    workday: NexusWorkdayAPI(client: client, myEmail: myEmail),
                    team: NexusTeamAPI(client: client, myEmail: myEmail),
                    tasks: NexusTaskAPI(client: client, myEmail: myEmail),
                    tickets: NexusTicketAPI(client: client, myEmail: myEmail),
                    help: NexusHelpAPI(client: client, myEmail: myEmail))
    }
}
